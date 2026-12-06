@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain

/// 値を集める（音の処理のスレッドや別のタスクから足す）
final class Collected<T: Sendable>: Sendable {
    private let items = Mutex<[T]>([])
    func append(_ item: T) { items.withLock { $0.append(item) } }
    var values: [T] { items.withLock { $0 } }
}

/// 一定の振幅の音のバッファ（形式は好きに選ぶ）
func toneBuffer(seconds: Double, amplitude: Float, sampleRate: Double = 48_000, channels: AVAudioChannelCount = 2) -> AVAudioPCMBuffer? {
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false) else { return nil }
    let frames = AVAudioFrameCount(seconds * sampleRate)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let data = buffer.floatChannelData else { return nil }
    buffer.frameLength = frames
    for c in 0..<Int(channels) {
        data[c].update(repeating: amplitude, count: Int(frames))
    }
    return buffer
}

/// 起きないことを確かめる前に、走っている処理に回る時間を渡す。起きないことは待つ以外に確かめようがないので、
/// 待つのはここだけにし、起きることは `eventually` で待つ
func settle() async {
    try? await Task.sleep(for: .milliseconds(50))
}

/// 待つ（上限つき。回帰で固まらず赤になるように）
func eventually(timeout: Duration = .seconds(10), _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

@Suite struct ChannelRecorderTests {
    let temp: TempRoot

    init() throws {
        temp = try TempRoot()
    }

    @Test func 届いた音の長さと書いた長さと無音で埋めた長さを数える() throws {
        let recorder = try ChannelRecorder(track: .remote, fileURL: temp.url.appendingPathComponent("audio-remote.caf"))
        let piece = try #require(toneBuffer(seconds: 0.5, amplitude: 0.25, sampleRate: 16_000))
        recorder.append(piece, startSeconds: 0)
        recorder.append(piece, startSeconds: 1.5)
        let counters = recorder.counters
        recorder.close()
        #expect(counters.inputFrames == 16_000)
        #expect(abs(counters.inputSeconds - 1.0) < 0.001)
        #expect(abs(counters.writtenSeconds - 2.0) < 0.05)
        #expect(abs(counters.filledSeconds - 1.0) < 0.05)
    }

    @Test func 十六kHzモノラル十六ビットで書き欠けを無音で埋めて認識へ時刻つきで流す() async throws {
        let url = temp.url.appendingPathComponent("audio-mic.caf")
        let levels = Collected<Float>()
        let recorder = try ChannelRecorder(track: .mic, fileURL: url, reporter: .init(level: { levels.append($0) }))
        let chunks = Task {
            var got: [TimedSamples] = []
            for await chunk in recorder.recognition { got.append(chunk) }
            return got
        }
        let piece = try #require(toneBuffer(seconds: 0.5, amplitude: 0.25))
        recorder.append(piece, startSeconds: 0)
        recorder.append(piece, startSeconds: 0.5)
        // 1 秒欠けた
        recorder.append(piece, startSeconds: 2.0)
        recorder.close()
        let got = await chunks.value

        // 認識へは 0.1 秒ずつにまとめて流す。欠けの手前で切り、欠けの後は 2.0 秒から数える
        #expect(got.allSatisfy { $0.samples.count <= ChannelRecorder.recognitionChunkFrames })
        let afterGap = try #require(got.firstIndex { $0.start >= 1.5 })
        #expect(abs(got[afterGap].start - 2.0) < 0.001)
        // 周波数の変換の立ち上がりで頭が短くなり、その分は無音で埋まる（認識へは空きとして渡る）。手前に戻ることはない
        #expect(Self.neverOverlaps(got))
        #expect(abs(Double(got.reduce(0) { $0 + $1.samples.count }) / 16_000 - 1.5) < 0.1)
        #expect(abs(recorder.secondsWritten - 2.5) < 0.05)
        #expect(recorder.writeFailures == 0)
        // 1 秒ぶん届いたところで大きさを 1 度知らせる
        #expect(levels.values.count == 1)
        #expect(abs((levels.values.first ?? 0) - AudioLevel.dbfs(rms: 0.25)) < 0.5)

        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 16_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16)
        #expect(abs(Double(file.length) / 16_000 - 2.5) < 0.05)
    }

    @Test func 閉じたあとは書かず流れも終わる() async throws {
        let url = temp.url.appendingPathComponent("audio-remote.caf")
        let recorder = try ChannelRecorder(track: .remote, fileURL: url)
        recorder.close()
        let piece = try #require(toneBuffer(seconds: 0.1, amplitude: 0.1))
        recorder.append(piece, startSeconds: 0)
        #expect(recorder.secondsWritten == 0)
        var count = 0
        for await _ in recorder.recognition { count += 1 }
        #expect(count == 0)
    }

    @Test func 機器の時計が速く少し先に書いていたら頭を削って合わせ直す() async throws {
        let url = temp.url.appendingPathComponent("audio-mic.caf")
        let recorder = try ChannelRecorder(track: .mic, fileURL: url)
        let chunks = Task {
            var got: [TimedSamples] = []
            for await chunk in recorder.recognition { got.append(chunk) }
            return got
        }
        recorder.append(try #require(toneBuffer(seconds: 1, amplitude: 0.1, sampleRate: 16_000, channels: 1)), startSeconds: 0)
        // 30 ms 手前から始まる（書いた位置が 30 ms 先に行っている）
        recorder.append(try #require(toneBuffer(seconds: 0.5, amplitude: 0.1, sampleRate: 16_000, channels: 1)), startSeconds: 0.97)
        #expect(abs(recorder.secondsWritten - 1.47) < 0.002, "\(recorder.secondsWritten)")
        // 0.5 秒の戻り（時計の飛び）は削らずに続けて書く
        recorder.append(try #require(toneBuffer(seconds: 0.5, amplitude: 0.1, sampleRate: 16_000, channels: 1)), startSeconds: 0.97)
        #expect(abs(recorder.secondsWritten - 1.97) < 0.002, "\(recorder.secondsWritten)")
        recorder.close()
        let got = await chunks.value
        // 削った後も時計の飛びの後も、認識へは前の終わりに続けて流す（16_000 + 7_520 + 8_000 標本）
        #expect(got.reduce(0) { $0 + $1.samples.count } == 31_520)
        #expect(got.first?.start == 0)
        #expect(Self.isContiguous(got))
    }

    /// 続いたかたまりの開始が、前までの標本数の累計とちょうど一致するか（標本の単位で。秒の丸めで手前に戻ると認識が止まる）
    static func isContiguous(_ chunks: [TimedSamples]) -> Bool {
        guard let first = chunks.first else { return true }
        var clock = AnalyzerClock(sampleRate: ChannelRecorder.sampleRate)
        var expected = Int64((first.start * ChannelRecorder.sampleRate).rounded())
        for chunk in chunks {
            guard Int64((chunk.start * ChannelRecorder.sampleRate).rounded()) == expected else { return false }
            _ = clock.place(startSeconds: chunk.start, frames: Int64(chunk.samples.count))
            expected += Int64(chunk.samples.count)
        }
        return clock.overlaps == 0
    }

    /// どのかたまりも、前のかたまりの終わりより手前から始まらないか（標本の単位で）
    static func neverOverlaps(_ chunks: [TimedSamples]) -> Bool {
        var end: Int64 = 0
        for chunk in chunks {
            let start = Int64((chunk.start * ChannelRecorder.sampleRate).rounded())
            guard start >= end else { return false }
            end = start + Int64(chunk.samples.count)
        }
        return true
    }

    @Test func 頭を除いたバッファ() throws {
        let buffer = try #require(toneBuffer(seconds: 0.01, amplitude: 0.1, sampleRate: 16_000, channels: 2))
        #expect(PCMConversion.dropping(0, from: buffer) === buffer)
        #expect(PCMConversion.dropping(60, from: buffer)?.frameLength == 100)
        #expect(PCMConversion.dropping(160, from: buffer) == nil)
    }

    @Test func 機器が変わって形式が変わっても続けて書く() async throws {
        let url = temp.url.appendingPathComponent("audio-mic.caf")
        let recorder = try ChannelRecorder(track: .mic, fileURL: url)
        recorder.append(try #require(toneBuffer(seconds: 0.5, amplitude: 0.1, sampleRate: 48_000, channels: 2)), startSeconds: 0)
        recorder.append(try #require(toneBuffer(seconds: 0.5, amplitude: 0.1, sampleRate: 16_000, channels: 1)), startSeconds: 0.5)
        recorder.close()
        #expect(abs(recorder.secondsWritten - 1.0) < 0.05, "\(recorder.secondsWritten)")
    }
}

@Suite struct MeetingStoreTests {
    let temp: TempRoot
    var store: MeetingStore { temp.meetingStore() }

    init() throws {
        temp = try TempRoot()
    }

    @Test func 会議を作り一覧に出して消せる() throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        let date = Date(timeIntervalSince1970: 1_794_456_306)
        let first = try store.create(setup: MeetingSetup(scene: .web), at: date, timeZone: tokyo)
        let second = try store.create(setup: MeetingSetup(scene: .inPerson), at: date, timeZone: tokyo)
        #expect(first.id == "2026-11-12_130506")
        #expect(second.id == "2026-11-12_130506-2")
        #expect(store.list().map(\.id).sorted() == [first.id, second.id])
        try store.delete(first.id)
        #expect(store.list().map(\.id) == [second.id])
        #expect(throws: MeetingStore.Failure.notFound) { try store.delete(first.id) }
        #expect(throws: MeetingStore.Failure.invalidID) { try store.delete("../x") }
    }

    @Test func 行を足し音声だけを消せる() throws {
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: Date())
        let u = Utterance(speaker: .me, start: 0, end: 1, text: "はい")
        try store.appendLine(try TranscriptLog.line(u), to: meta.id, .liveTranscript)
        try store.appendLine(try TranscriptLog.line(u), to: meta.id, .liveTranscript)
        #expect(try store.transcript(meta.id).count == 2)
        try store.write(Data("x".utf8), to: meta.id, .audioMic)
        #expect(store.hasAudio(meta.id))
        try store.deleteAudio(meta.id)
        #expect(store.hasAudio(meta.id) == false)
        #expect(try store.transcript(meta.id).count == 2)
    }

    @Test func 閉じずに終わった音声も長さを読める() throws {
        let meta = try store.create(setup: MeetingSetup(scene: .inPerson), at: Date())
        let scratch = temp.url.appending(path: "open.caf")
        let recorder = try ChannelRecorder(track: .mic, fileURL: scratch)
        recorder.append(try #require(toneBuffer(seconds: 2, amplitude: 0.1)), startSeconds: 0)
        // 閉じる前のファイルを写す（録音中に落ちたときに残る形）
        try FileManager.default.copyItem(at: scratch, to: try store.url(meta.id, .audioMic))
        recorder.close()
        let seconds = try #require(store.audioSeconds(meta.id))
        #expect(abs(seconds - 2) < 0.05)
        let copy = try AVAudioFile(forReading: try store.url(meta.id, .audioMic))
        #expect(copy.length > 0)
        // 音声が無ければ nil
        let empty = try store.create(setup: MeetingSetup(scene: .inPerson), at: Date())
        #expect(store.audioSeconds(empty.id) == nil)
    }

    @Test func 記録を読めないフォルダは一覧から飛ばす() throws {
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: Date())
        try FileManager.default.createDirectory(at: store.root.appending(path: "2026-01-01_000000"), withIntermediateDirectories: true)
        #expect(store.list().map(\.id) == [meta.id])
        #expect(store.freeBytes() != nil)
    }
}


@Suite struct RecognitionRaceTests {
    struct Broken: Error {}

    @Test func 結果の側が失敗したら入力の終わりを待たずにすぐ投げる() async throws {
        let (input, _) = AsyncStream<Int>.makeStream()
        let fedUntil = Collected<String>()
        let cleaned = Collected<Bool>()
        let started = ContinuousClock.now
        await #expect(throws: Broken.self) {
            try await LiveRecognizer.race(
                results: {
                    try await Task.sleep(for: .milliseconds(50))
                    throw Broken()
                },
                feed: {
                    // 入力は終わらない（取り消されたら抜ける）
                    for await _ in input {}
                    fedUntil.append(Task.isCancelled ? "cancelled" : "ended")
                },
                onFailure: { cleaned.append(true) }
            )
        }
        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(fedUntil.values == ["cancelled"])
        #expect(cleaned.values == [true])
    }

    @Test func 両方が終われば戻る() async throws {
        let order = Collected<String>()
        try await LiveRecognizer.race(
            results: { order.append("results") },
            feed: { order.append("feed") },
            onFailure: { order.append("cleanup") }
        )
        #expect(Set(order.values) == ["results", "feed"])
    }
}

@Suite struct DeviceRecoveryTests {
    final class Script: Sendable {
        private let results: Mutex<[RebuildOutcome]>
        private let calls = Mutex(0)
        init(_ results: [RebuildOutcome]) { self.results = Mutex(results) }
        var count: Int { calls.withLock { $0 } }
        func next() -> RebuildOutcome {
            calls.withLock { $0 += 1 }
            return results.withLock { $0.isEmpty ? .reopened(switchedDevice: true) : $0.removeFirst() }
        }
    }

    let noWait: @Sendable (Duration) async throws -> Void = { _ in }

    @Test func 機器を替えて開き直せたら知らせる() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script([.reopened(switchedDevice: true)])
        let recovery = DeviceRecovery(name: "t", sleep: noWait, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { events.values == [.rebuilt] })
    }

    @Test func 機器が同じなら続けても同じ機器で開き直しても人には知らせない() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script([.kept, .reopened(switchedDevice: false)])
        let recovery = DeviceRecovery(name: "t", sleep: noWait, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { script.count == 1 })
        recovery.trigger()
        #expect(await eventually { script.count == 2 })
        await settle()
        #expect(events.values == [.reopenedSameDevice])
    }

    @Test func 失ったと知らせたあとは同じ機器に戻っても知らせる() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script([.failed, .kept, .failed, .reopened(switchedDevice: false)])
        let recovery = DeviceRecovery(name: "t", delays: [.zero, .zero], sleep: noWait, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { events.values == [.lost, .rebuilt] })
        recovery.trigger()
        #expect(await eventually { events.values == [.lost, .rebuilt, .lost, .rebuilt] })
        #expect(script.count == 4)
    }

    @Test func だめなら試し直し尽きたら諦めて以後は知らせない() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script([.failed, .failed, .reopened(switchedDevice: true)])
        let recovery = DeviceRecovery(name: "t", delays: [.zero, .zero, .zero], sleep: noWait, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { events.values == [.lost, .rebuilt] })
        #expect(script.count == 3)

        let failing = Collected<AudioSourceEvent>()
        let never = Script(Array(repeating: .failed, count: 10))
        let gaveUp = DeviceRecovery(name: "t", delays: [.zero, .zero], sleep: noWait, rebuild: { never.next() }, event: { failing.append($0) })
        gaveUp.trigger()
        #expect(await eventually { failing.values == [.lost, .failed] })
        #expect(never.count == 3)
        gaveUp.trigger()
        await settle()
        #expect(failing.values == [.lost, .failed])
    }

    @Test func 止めたあとは知らせず試し直しもやめる() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script(Array(repeating: .failed, count: 10))
        let (gate, open) = AsyncStream<Void>.makeStream()
        let recovery = DeviceRecovery(name: "t", delays: [.zero, .zero], sleep: { _ in for await _ in gate { break } }, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { events.values == [.lost] })
        recovery.cancel()
        open.yield()
        open.yield()
        open.finish()
        await settle()
        #expect(events.values == [.lost])
        #expect(script.count == 1)
        recovery.trigger()
        await settle()
        #expect(script.count == 1)
    }

    @Test func 作り直しの最中の知らせはまとめてもう1度だけ作り直す() async {
        let events = Collected<AudioSourceEvent>()
        let script = Script([.failed])
        let (gate, open) = AsyncStream<Void>.makeStream()
        let recovery = DeviceRecovery(name: "t", delays: [.zero], sleep: { _ in for await _ in gate { break } }, rebuild: { script.next() }, event: { events.append($0) })
        recovery.trigger()
        #expect(await eventually { events.values == [.lost] })
        recovery.trigger()
        recovery.trigger()
        open.yield()
        #expect(await eventually { events.values == [.lost, .rebuilt, .rebuilt] })
        #expect(script.count == 3)
        open.finish()
    }
}
