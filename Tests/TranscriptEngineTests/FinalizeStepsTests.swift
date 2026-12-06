import AVFoundation
import Foundation
import Synchronization
import Testing
import TranscriptDomain
@testable import TranscriptEngine

final class FakeSteps: FinalizeSteps {
    struct Call: Equatable {
        var chunks: [TimeSpan]
        var language: MeetingLanguage
    }

    let spans: [TimeSpan]
    let failOnBatch: Int?
    private let calls = Mutex<[Call]>([])

    init(spans: [TimeSpan] = [], failOnBatch: Int? = nil) {
        self.spans = spans
        self.failOnBatch = failOnBatch
    }

    var transcribed: [Call] { calls.withLock { $0 } }

    func prepare() async throws(FinalizeFailure) {}
    func readAudio(_ url: URL) async throws(FinalizeFailure) -> [Float] { [] }
    func speechSpans(_ samples: [Float]) async throws(FinalizeFailure) -> [TimeSpan] { spans }
    func diarize(_ samples: [Float]) async throws(FinalizeFailure) -> [SpeakerSegment] { [] }

    func transcribe(_ samples: [Float], chunks: [TimeSpan], language: MeetingLanguage) async throws(FinalizeFailure) -> [RecognizedText] {
        let batch = calls.withLock { calls in
            calls.append(Call(chunks: chunks, language: language))
            return calls.count
        }
        if batch == failOnBatch { throw .transcription }
        return chunks.map { RecognizedText(start: $0.start, end: $0.end, text: "\($0.start)") }
    }
}

@Suite struct FinalizePassTests {
    static func span(_ start: Double, _ end: Double) -> TimeSpan { TimeSpan(start: start, end: end) }

    @Test func 切り出しは16kHzの標本で始まりを切り下げ終わりを切り上げ音声の中に収める() {
        let samples = (0..<48_000).map(Float.init)
        #expect(FinalizePass.sampleRate == 16_000)
        let middle = FinalizePass.slice(samples, Self.span(1, 2))
        #expect(middle.count == 16_000 && middle.first == 16_000 && middle.last == 31_999)
        let rounded = FinalizePass.slice(samples, Self.span(0.00004, 0.00007))
        #expect(rounded == [0, 1])
        #expect(FinalizePass.slice(samples, Self.span(-5, 0.5)).count == 8000)
        #expect(FinalizePass.slice(samples, Self.span(2.5, 99)).count == 8000)
        #expect(FinalizePass.slice(samples, Self.span(9, 10)).isEmpty)
        #expect(FinalizePass.slice(samples, Self.span(2, 1)).isEmpty)
        #expect(FinalizePass.slice([], Self.span(0, 1)).isEmpty)
    }

    @Test func 塊は音声の区間を近いものどうしつないで作る() async throws {
        let steps = FakeSteps(spans: [Self.span(10, 12), Self.span(0, 1), Self.span(2, 3), Self.span(5, 5)])
        let chunks = try await FinalizePass.chunks([], steps: steps)
        #expect(chunks == [Self.span(0, 3), Self.span(10, 12)])
    }

    @Test func 塊を16ずつ順にかけ進み具合を出し結果を順につなぐ() async throws {
        let steps = FakeSteps()
        let chunks = (0..<40).map { Self.span(Double($0), Double($0) + 0.5) }
        let progress = Mutex<[Double]>([])
        let texts = try await FinalizePass.transcribe([], chunks: chunks, steps: steps, language: .english) { value in
            progress.withLock { $0.append(value) }
        }
        #expect(steps.transcribed.map(\.chunks.count) == [16, 16, 8])
        #expect(steps.transcribed.allSatisfy { $0.language == .english })
        #expect(steps.transcribed.flatMap(\.chunks) == chunks)
        #expect(texts.map(\.start) == chunks.map(\.start))
        #expect(progress.withLock { $0 } == [0, 0.4, 0.8])
    }

    @Test func 塊が無ければ何もかけず既定の言語は日本語() async throws {
        let steps = FakeSteps()
        #expect(try await FinalizePass.transcribe([], chunks: [], steps: steps).isEmpty)
        _ = try await FinalizePass.transcribe([], chunks: [Self.span(0, 1)], steps: steps)
        #expect(steps.transcribed.map(\.language) == [.japanese])
    }

    @Test func 段の失敗はそのまま返し残りの塊はかけない() async {
        let steps = FakeSteps(failOnBatch: 2)
        let chunks = (0..<40).map { Self.span(Double($0), Double($0) + 0.5) }
        await #expect(throws: FinalizeFailure.transcription) {
            try await FinalizePass.transcribe([], chunks: chunks, steps: steps)
        }
        #expect(steps.transcribed.count == 2)
    }

    @Test func 取り消されていれば塊をかけずに止める() async {
        let steps = FakeSteps()
        let task = Task { () async -> FinalizeFailure? in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(FinalizeFailure) {
                _ = try await FinalizePass.transcribe([], chunks: [Self.span(0, 1)], steps: steps)
                return nil
            } catch {
                return error
            }
        }
        #expect(await task.value == .cancelled)
        #expect(steps.transcribed.isEmpty)
    }
}

@Suite struct DiarizationConfigTests {
    @Test func 何も書かなければSDKの既定のまま() throws {
        let spec = try DiarizationSpec(DiarizationSpec.defaultOffline)
        let offline = DiarizationConfig.offline(spec)
        let base = DiarizationConfig.offline(try DiarizationSpec(""))
        #expect(offline.clustering.threshold == base.clustering.threshold)
        #expect(offline.clustering.numSpeakers == nil && offline.clustering.minSpeakers == nil && offline.clustering.maxSpeakers == nil)
        #expect(offline.embedding.minSegmentDurationSeconds == base.embedding.minSegmentDurationSeconds)
        let online = DiarizationConfig.online(spec)
        #expect(online.clusteringThreshold == DiarizationConfig.online(try DiarizationSpec("")).clusteringThreshold)
    }

    @Test func 会議の後の設定を鍵ごとにSDKの値へ写す() throws {
        let spec = try DiarizationSpec("thr=0.61,fa=0.07,fb=0.8,num=3,min=2,max=5,excl=1,gap=0.25,zv=0,step=0.3,minseg=0.5,exov=0")
        let c = DiarizationConfig.offline(spec)
        #expect(c.clustering.threshold == 0.61)
        #expect(c.clustering.warmStartFa == 0.07 && c.clustering.warmStartFb == 0.8)
        #expect(c.clustering.numSpeakers == 3 && c.clustering.minSpeakers == 2 && c.clustering.maxSpeakers == 5)
        #expect(c.postProcessing.exclusiveSegments == true && c.postProcessing.minGapDurationSeconds == 0.25)
        #expect(c.zeroVoteReembed.enabled == false)
        #expect(c.segmentation.stepRatio == 0.3)
        #expect(c.embedding.minSegmentDurationSeconds == 0.5 && c.embedding.excludeOverlap == false)
    }

    @Test func 採った設定は短い区間を拾い直しを有効にする() throws {
        let c = DiarizationConfig.offline(try DiarizationSpec(DiarizationSpec.adoptedOffline))
        #expect(c.embedding.minSegmentDurationSeconds == 0.5 && c.zeroVoteReembed.enabled == true)
    }

    @Test func 会議中の設定は使う鍵だけをFloatで写す() throws {
        let c = DiarizationConfig.online(try DiarizationSpec("online,thr=0.6,minspeech=0.4,minupd=1.5,overlap=2"))
        #expect(c.clusteringThreshold == 0.6 && c.minSpeechDuration == 0.4)
        #expect(c.minEmbeddingUpdateDuration == 1.5 && c.chunkOverlap == 2)
    }
}

@Suite struct LiveFinalizeStepsTests {
    let temp: TempRoot

    init() throws {
        temp = try TempRoot()
    }

    @Test func 使うモデルは区間と話者分離とWhisperと語の表() {
        #expect(LiveFinalizeSteps.models == [.vad, .diarizerOffline, .whisperTurbo, .whisperTokenizer])
        #expect(LiveFinalizeSteps.whisperFolder.hasSuffix(LiveFinalizeSteps.whisperModel))
        #expect(EngineLinkage.linkedLibraries.count == 2)
    }

    @Test func 二のWhisperは1本ずつ回しメモリを手がかりのログに出せる() {
        #expect(FinalizePass.whisperWorkers == 1)
        #expect(ProcessMemory.footprintMB() > 0)
        FinalizeTrace.whisper([TimeSpan(start: 3, end: 10), TimeSpan(start: 12, end: 20)], workers: FinalizePass.whisperWorkers)
        FinalizeTrace.whisper([], workers: 1)
        FinalizeTrace.diarize(sampleCount: 32_000)
    }

    @Test func モデルが置かれていなければ読み込まずに止める() async throws {
        let steps = LiveFinalizeSteps(modelRoot: temp.url)
        await #expect(throws: FinalizeFailure.modelsMissing) { try await steps.prepare() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.url.path).isEmpty)
    }

    @Test func 読み込む前の段は読み込めていないと返す() async {
        let steps = LiveFinalizeSteps(modelRoot: temp.url, wordTimestamps: false)
        let samples = [Float](repeating: 0, count: 16_000)
        await #expect(throws: FinalizeFailure.modelLoad) { try await steps.speechSpans(samples) }
        await #expect(throws: FinalizeFailure.modelLoad) {
            try await steps.transcribe(samples, chunks: [TimeSpan(start: 0, end: 1)], language: .japanese)
        }
        await #expect(throws: FinalizeFailure.modelLoad) { try await steps.diarize(samples) }
        await #expect(throws: FinalizeFailure.modelLoad) { try await steps.diarize(samples, spec: try DiarizationSpec("thr=0.5")) }
    }

    @Test func 音声は16kHzの1本に直して読み読めなければそう返す() async throws {
        let url = temp.url.appendingPathComponent("tone.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let steps = LiveFinalizeSteps(modelRoot: temp.url)
        let samples = try await steps.readAudio(url)
        #expect(abs(samples.count - 16_000) <= 16)
        await #expect(throws: FinalizeFailure.audioUnreadable) { try await steps.readAudio(temp.url.appendingPathComponent("none.wav")) }
    }
}
