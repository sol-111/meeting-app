import AppLogging
@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
import Synchronization

/// 認識に渡す音のかたまり（16 kHz・mono。開始は会議の開始からの秒）
public struct TimedSamples: Sendable, Equatable {
    public var start: Double
    public var samples: [Float]

    public init(start: Double, samples: [Float]) {
        self.start = start
        self.samples = samples
    }
}

/// 録音の 1 経路。届いた音を 16 kHz・mono に変え、欠けを無音で埋めて CAF（16 bit）に書き、認識へ流す
/// （docs/decisions/2026-11-11_meeting-advisor.md「時刻と欠け」「実装で決めたこと」）。
///
/// - ファイルへの書き込みは `append` の中で同期に行う（待ち行列を持たないので、捨てる経路が無い）
/// - 認識へは `.bufferingNewest` で流し、捨てた数を数える
/// - `append` は音の処理のスレッドから呼ばれる。状態は Mutex で守る
public final class ChannelRecorder: Sendable {
    public static let sampleRate = 16_000.0
    /// 認識へ流す 1 かたまりの長さ（標本）。機器の IO（10 ms 前後）ごとに流すと、待ちの数が秒に直せないのでまとめる
    public static let recognitionChunkFrames = 1_600
    /// 認識が遅れたときに持っておくかたまりの数（0.1 秒 × この数 = 30 秒。認識の準備に数秒かかっても冒頭を捨てない）
    public static let recognitionBuffering = 300
    /// 無音を書くときの 1 回の長さ（フレーム）
    static let silenceChunk = 16_000

    private static let log = AppLog.logger("ChannelRecorder")

    public let track: AudioTrack
    /// 認識への最初の流れ。認識が止まって始め直すときは `reopenRecognition()` で新しい流れを取る
    public let recognition: AsyncStream<TimedSamples>
    private let state: Mutex<State>
    private let reporter: Reporter

    /// 知らせる先（音の処理のスレッドから呼ぶので、重い処理をしない）
    public struct Reporter: Sendable {
        /// 1 秒ごとの大きさ（dBFS）
        public var level: @Sendable (Float) -> Void
        /// 書き込みに失敗した回数（失敗のたび）
        public var writeFailed: @Sendable (Int) -> Void
        /// 認識へ渡せず捨てた数（捨てたたび）
        public var dropped: @Sendable (Int) -> Void

        public init(
            level: @escaping @Sendable (Float) -> Void = { _ in },
            writeFailed: @escaping @Sendable (Int) -> Void = { _ in },
            dropped: @escaping @Sendable (Int) -> Void = { _ in }
        ) {
            self.level = level
            self.writeFailed = writeFailed
            self.dropped = dropped
        }
    }

    struct State: ~Copyable {
        var file: AVAudioFile?
        var converter: AVAudioConverter?
        var timeline = TrackTimeline(sampleRate: ChannelRecorder.sampleRate)
        var writeFailures = 0
        var dropped = 0
        var inputFrames: Int64 = 0
        var inputSeconds = 0.0
        var filledFrames: Int64 = 0
        var squares: Float = 0
        var levelFrames = 0
        var closed = false
        var batch = RecognitionBatch(frames: ChannelRecorder.recognitionChunkFrames, sampleRate: ChannelRecorder.sampleRate)
        var continuation: AsyncStream<TimedSamples>.Continuation?
    }

    /// 書く形式（16 kHz・mono・16 bit の整数）
    static var fileSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }

    /// 変換の先（16 kHz・mono・Float32）
    static let processingFormat: AVAudioFormat? = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)

    public enum Failure: Error, Equatable, Sendable {
        case format
        case file
    }

    public init(track: AudioTrack, fileURL: URL, reporter: Reporter = Reporter()) throws(Failure) {
        guard let processing = Self.processingFormat else { throw .format }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forWriting: fileURL, settings: Self.fileSettings, commonFormat: processing.commonFormat, interleaved: false)
        } catch {
            Self.log.error("録音ファイルを作れません: \(String(describing: type(of: error)), privacy: .public)")
            throw .file
        }
        self.track = track
        self.reporter = reporter
        let (stream, continuation) = Self.makeRecognitionStream()
        var initial = State()
        initial.file = file
        initial.continuation = continuation
        state = Mutex(initial)
        recognition = stream
    }

    /// 書いた長さ（秒）
    public var secondsWritten: Double { state.withLock { $0.timeline.secondsWritten } }
    public var writeFailures: Int { state.withLock { $0.writeFailures } }
    public var droppedChunks: Int { state.withLock { $0.dropped } }
    /// 頭を削った標本数（機器の時計が速かった分）
    public var trimmedFrames: Int64 { state.withLock { $0.timeline.trimmedFrames } }
    /// 時計が手前に飛んだ回数
    public var backwardJumps: Int { state.withLock { $0.timeline.backwardJumps } }
    /// 録れているかの見張りに渡す累計
    public var counters: TrackCounters {
        state.withLock { s in
            TrackCounters(
                inputFrames: s.inputFrames, inputSeconds: s.inputSeconds,
                writtenSeconds: s.timeline.secondsWritten, filledSeconds: Double(s.filledFrames) / Self.sampleRate
            )
        }
    }

    /// 届いた音を足す。`startSeconds` は会議の開始からの秒（host time から換算したもの）
    public func append(_ buffer: AVAudioPCMBuffer, startSeconds: Double) {
        guard let processing = Self.processingFormat else { return }
        var level: Float?
        var failures: Int?
        var dropped: Int?
        state.withLock { s in
            guard !s.closed, buffer.frameLength > 0 else { return }
            s.inputFrames += Int64(buffer.frameLength)
            if buffer.format.sampleRate > 0 { s.inputSeconds += Double(buffer.frameLength) / buffer.format.sampleRate }
            // 機器が変わると形式が変わる。変換器を作り直す
            if s.converter?.inputFormat != buffer.format {
                s.converter = AVAudioConverter(from: buffer.format, to: processing)
                s.converter?.downmix = true
            }
            guard let converter = s.converter, let output = PCMConversion.convert(buffer, with: converter, to: processing) else {
                s.writeFailures += 1
                failures = s.writeFailures
                return
            }
            guard output.frameLength > 0 else { return }
            // 時刻を合わせる。機器の時計が速くて少し先に書いていたら、頭を削って合わせ直す
            let placement = s.timeline.plan(startSeconds: startSeconds, frames: Int(output.frameLength))
            s.timeline.record(placement)
            if placement.jumpedBack, s.timeline.backwardJumps == 1 { Self.log.warning("音の時刻が手前に戻りました（削らずに続けて書きます）") }
            guard let body = PCMConversion.dropping(placement.skip, from: output) else { return }
            let frames = Int(body.frameLength)
            let chunkStart = Double(s.timeline.framesWritten + Int64(placement.silence)) / Self.sampleRate
            // 書けたぶんだけ位置を進める（書けなかったぶんは、次のバッファの前の無音で埋まる）
            if let file = s.file {
                do {
                    try Self.writeSilence(placement.silence, to: file, format: processing)
                    s.timeline.advance(silence: placement.silence)
                    s.filledFrames += Int64(max(0, placement.silence))
                    try file.write(from: body)
                    s.timeline.advance(frames: frames)
                } catch {
                    s.writeFailures += 1
                    failures = s.writeFailures
                }
            }
            let samples = PCMConversion.samples(body)
            for chunk in s.batch.add(start: chunkStart, samples: samples) {
                if case .dropped = s.continuation?.yield(chunk) {
                    s.dropped += 1
                    dropped = s.dropped
                }
            }
            s.squares += samples.reduce(0) { $0 + $1 * $1 }
            s.levelFrames += frames
            if s.levelFrames >= Int(Self.sampleRate) {
                level = AudioLevel.dbfs(rms: (s.squares / Float(s.levelFrames)).squareRoot())
                s.squares = 0
                s.levelFrames = 0
            }
        }
        if let failures { reporter.writeFailed(failures) }
        if let dropped { reporter.dropped(dropped) }
        if let level { reporter.level(level) }
    }

    /// ファイルを閉じ、認識への流れを終える（何度呼んでもよい）
    public func close() {
        state.withLock { s in
            if !s.closed, let rest = s.batch.flush() { s.continuation?.yield(rest) }
            s.file = nil
            s.closed = true
            s.continuation?.finish()
        }
    }

    /// 認識への流れを新しくする（止まった認識を始め直すとき）。前の流れは終える。閉じたあとは終わった流れを返す
    public func reopenRecognition() -> AsyncStream<TimedSamples> {
        let (stream, continuation) = Self.makeRecognitionStream()
        state.withLock { s in
            s.continuation?.finish()
            if s.closed {
                continuation.finish()
                s.continuation = nil
            } else {
                s.continuation = continuation
            }
        }
        return stream
    }

    static func makeRecognitionStream() -> (AsyncStream<TimedSamples>, AsyncStream<TimedSamples>.Continuation) {
        AsyncStream.makeStream(of: TimedSamples.self, bufferingPolicy: .bufferingNewest(recognitionBuffering))
    }

    static func writeSilence(_ frames: Int, to file: AVAudioFile, format: AVAudioFormat) throws {
        var rest = frames
        while rest > 0 {
            let n = min(rest, silenceChunk)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
            buffer.frameLength = AVAudioFrameCount(n)
            // 作ったばかりのバッファは 0 とは限らないので埋める
            if let channel = buffer.floatChannelData {
                channel[0].update(repeating: 0, count: n)
            }
            try file.write(from: buffer)
            rest -= n
        }
    }
}

/// PCM の変換
enum PCMConversion {
    /// 変換器で 1 つのバッファを変える。変換器は前の続きの状態を持つ（サンプル周波数の変換で端数を持ち越す）。
    /// 周波数が同じときは `convert(to:from:)` を使う（入力を渡す形の変換は、同じ周波数だと 4096 フレームで切れて残りを捨てた）
    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        if buffer.format.sampleRate == format.sampleRate {
            do {
                try converter.convert(to: output, from: buffer)
                return output
            } catch {
                return nil
            }
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error else { return nil }
        return output
    }

    /// 頭から `count` フレームを除いたバッファ（Float32 のバッファだけ）。除かなければそのまま、全部除いたら nil
    static func dropping(_ count: Int, from buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard count > 0 else { return buffer }
        let rest = Int(buffer.frameLength) - count
        guard rest > 0, let source = buffer.floatChannelData,
              let trimmed = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(rest)),
              let target = trimmed.floatChannelData
        else { return nil }
        for channel in 0..<Int(buffer.format.channelCount) {
            target[channel].update(from: source[channel].advanced(by: count), count: rest)
        }
        trimmed.frameLength = AVAudioFrameCount(rest)
        return trimmed
    }

    /// 1 チャンネル目のサンプル（Float32 のバッファだけ）
    static func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channel = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }

    /// サンプルから 16 kHz・mono・Float32 のバッファを作る
    static func buffer(_ samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, samples.count))),
              let channel = buffer.floatChannelData
        else { return nil }
        samples.withUnsafeBufferPointer { src in
            guard let base = src.baseAddress else { return }
            channel[0].update(from: base, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// 認識へ流す音を、続いている間だけ決まった長さにまとめる。空き（捨てた分・無音で埋めた分）があれば、そこで切って流す
struct RecognitionBatch {
    let frames: Int
    let sampleRate: Double
    private var start: Double = 0
    private var samples: [Float] = []

    init(frames: Int, sampleRate: Double) {
        self.frames = max(1, frames)
        self.sampleRate = sampleRate
    }

    /// 足して、まとまった分を返す
    mutating func add(start chunkStart: Double, samples chunk: [Float]) -> [TimedSamples] {
        var out: [TimedSamples] = []
        if !samples.isEmpty {
            let end = start + Double(samples.count) / sampleRate
            // 続いていない（半標本より離れている）なら、前の分をそこで流す
            if abs(chunkStart - end) * sampleRate > 0.5, let rest = flush() { out.append(rest) }
        }
        if samples.isEmpty { start = chunkStart }
        samples += chunk
        while samples.count >= frames {
            out.append(TimedSamples(start: start, samples: Array(samples.prefix(frames))))
            samples.removeFirst(frames)
            start += Double(frames) / sampleRate
        }
        return out
    }

    /// 残りを流す（無ければ nil）
    mutating func flush() -> TimedSamples? {
        guard !samples.isEmpty else { return nil }
        defer { samples = [] }
        return TimedSamples(start: start, samples: samples)
    }
}
