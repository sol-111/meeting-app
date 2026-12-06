import AppLogging
@preconcurrency import AVFoundation
import Foundation
import MeetingDomain
import OnDeviceSpeech
import Speech
import TranscriptDomain

/// ① の認識の知らせ
public enum RecognitionUpdate: Equatable, Sendable {
    /// 確定前の文（同じ区間の中で何度も来る）
    case partial(String)
    /// 確定した文（時刻は会議の開始からの秒）
    case final(RecognizedText)
}

/// ① の認識。録音側が持つ音（`ChannelRecorder.recognition`）を受け取って文字にする。
/// `SpeechInput.listen` はマイク専用で中に `AVAudioEngine` を持つので、音の流れを受け取る口を別に置く
/// （docs/decisions/2026-11-11_meeting-advisor.md「何を作るか」）。テストでは差し替える
public typealias Recognize = @Sendable (AsyncStream<TimedSamples>, RecognitionContext) -> AsyncThrowingStream<RecognitionUpdate, any Error>

public struct RecognitionContext: Equatable, Sendable {
    public var language: MeetingLanguage
    public var terms: [String]

    public init(language: MeetingLanguage = .japanese, terms: [String] = []) {
        self.language = language
        self.terms = terms
    }
}

public enum LiveRecognizer {
    private static let log = AppLog.logger("LiveRecognizer")

    /// `SpeechTranscriber`（会議の言語の地域つきの識別子）。時刻つきで渡し（`bufferStartTime`）、時刻つきで受け取る（`audioTimeRange`）。
    /// 流れを捨てる（タスクを止める）と認識も止める。
    /// 会議中の文字は速さを優先して `.fastResults` を付ける（話してから文字が出るまでの遅れを縮める。少し粗くなるが、
    /// 会議の後に Whisper で確定版を作り直すので、残る文字起こしの質には効かない）
    public static let speechTranscriber: Recognize = { input, context in
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: RecognitionUpdate.self)
        let task = Task {
            do {
                try await run(input, context: context) { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public enum Failure: Error, Equatable, Sendable {
        /// 認識に渡す音の形式を決められない
        case format
    }

    private static func run(_ input: AsyncStream<TimedSamples>, context recognition: RecognitionContext, emit: @escaping @Sendable (RecognitionUpdate) -> Void) async throws {
        let locale = Locale(identifier: recognition.language.speechLocaleIdentifier)
        let terms = recognition.terms
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )
        try await OnDeviceSpeech.prepare(transcriber, locale: locale) { log.info("認識モデルを入れる: \(locale.identifier, privacy: .public)") }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let source = ChannelRecorder.processingFormat,
              let converter = AVAudioConverter(from: source, to: format)
        else { throw Failure.format }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (analyzerInput, builder) = AsyncStream<AnalyzerInput>.makeStream()

        if !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: terms]
            do {
                try await analyzer.setContext(context)
            } catch {
                log.error("認識に用語の辞書を渡せません（辞書なしで続けます）: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
        do {
            try await analyzer.start(inputSequence: analyzerInput)
        } catch {
            builder.finish()
            await analyzer.cancelAndFinishNow()
            throw error
        }

        // 結果を読む側が途中で失敗したら、入力が終わるのを待たずにすぐ知らせる（止めるまで分からない、をなくす）
        try await race(
            results: {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        let start = result.range.start.seconds
                        let end = start + result.range.duration.seconds
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, start.isFinite, end.isFinite else { continue }
                        emit(.final(RecognizedText(start: max(0, start), end: max(start, end), text: text)))
                    } else {
                        emit(.partial(text))
                    }
                }
            },
            feed: {
                var problems = 0
                var clock = AnalyzerClock(sampleRate: format.sampleRate)
                for await chunk in input {
                    if Task.isCancelled { break }
                    guard let buffer = PCMConversion.buffer(chunk.samples, format: source),
                          let converted = PCMConversion.convert(buffer, with: converter, to: format),
                          converted.frameLength > 0
                    else {
                        problems += 1
                        continue
                    }
                    let startFrame = clock.place(startSeconds: chunk.start, frames: Int64(converted.frameLength))
                    builder.yield(AnalyzerInput(buffer: converted, bufferStartTime: CMTime(value: startFrame, timescale: clock.timescale)))
                }
                builder.finish()
                if problems > 0 { log.error("認識に渡す音の変換に失敗した回数: \(problems, privacy: .public)") }
                if clock.overlaps > 0 { log.info("認識に渡す音の頭を前の終わりにそろえた回数: \(clock.overlaps, privacy: .public)") }
                if Task.isCancelled {
                    await analyzer.cancelAndFinishNow()
                    return
                }
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            },
            onFailure: {
                builder.finish()
                await analyzer.cancelAndFinishNow()
            }
        )
    }

    /// 入力を流す側（`feed`）と結果を読む側（`results`）を並べて走らせる。どちらかが失敗したら、もう片方を取り消して
    /// `onFailure` で後片付けをしてから、その失敗を投げる。両方が終わったら戻る
    static func race(
        results: @escaping @Sendable () async throws -> Void,
        feed: @escaping @Sendable () async throws -> Void,
        onFailure: @escaping @Sendable () async -> Void = {}
    ) async throws {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await results() }
                group.addTask { try await feed() }
                // next() は子の失敗をすぐ投げる（waitForAll は全部の終わりを待ってから投げる）
                while try await group.next() != nil {}
            }
        } catch {
            await onFailure()
            throw error
        }
    }
}

/// 認識（`SpeechAnalyzer`）に渡す音の時刻を決める。前の音の終わりより 1 標本でも手前を渡すと `audioDisordered` で認識が止まる。
/// 実機で止まった原因は、`CMTime(seconds: k / 16000, preferredTimescale: 16000)` が k によって k - 1 を返す丸めだった（約 4 秒で起きる）。
/// そのため時刻は認識の形式の標本数（整数）で持つ。録音側の位置（会議の開始からの秒）を使い、変換で長さがずれるなどして
/// 前の音と重なるときは前の終わりにそろえる。空き（流れで捨てた分・無音で埋めた分）はそのまま空ける
struct AnalyzerClock {
    let timescale: CMTimeScale
    private(set) var nextFrame: Int64 = 0
    /// 前の終わりにそろえた回数
    private(set) var overlaps = 0

    init(sampleRate: Double) {
        timescale = CMTimeScale(sampleRate.rounded())
    }

    /// この音を置く位置（標本の番号）を返し、次の位置を進める
    mutating func place(startSeconds: Double, frames: Int64) -> Int64 {
        let wanted = Int64((max(0, startSeconds) * Double(timescale)).rounded())
        let start: Int64
        if wanted < nextFrame {
            start = nextFrame
            overlaps += 1
        } else {
            start = wanted
        }
        nextFrame = start + max(0, frames)
        return start
    }
}
