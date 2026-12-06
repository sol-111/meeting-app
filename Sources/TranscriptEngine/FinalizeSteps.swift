import AppLogging
import FluidAudio
import Foundation
import TranscriptDomain
import WhisperKit

public protocol FinalizeSteps: Sendable {
    func prepare() async throws(FinalizeFailure)
    func readAudio(_ url: URL) async throws(FinalizeFailure) -> [Float]
    func speechSpans(_ samples: [Float]) async throws(FinalizeFailure) -> [TimeSpan]
    func transcribe(_ samples: [Float], chunks: [TimeSpan], language: MeetingLanguage) async throws(FinalizeFailure) -> [RecognizedText]
    func diarize(_ samples: [Float]) async throws(FinalizeFailure) -> [SpeakerSegment]
    /// 声の特徴を取るモデルだけを読む（「自分の声を覚える」。Whisper は読まない）
    func prepareVoice() async throws(FinalizeFailure)
    /// 区間ごとの声の特徴（256 次元。長さ 1 にはしていない）。区間と同じ順
    func voiceEmbeddings(_ samples: [Float], spans: [TimeSpan]) async throws(FinalizeFailure) -> [[Float]]
}

extension FinalizeSteps {
    public func prepareVoice() async throws(FinalizeFailure) {}

    public func voiceEmbeddings(_ samples: [Float], spans: [TimeSpan]) async throws(FinalizeFailure) -> [[Float]] { [] }
}

/// 区間ごとの特徴を長さ付きで束ねて重心にする
public enum VoiceExtraction {
    public static func centroid(_ samples: [Float], spans: [TimeSpan], steps: any FinalizeSteps) async throws(FinalizeFailure) -> VoiceCentroid? {
        let picked = VoiceSpans.pick(spans)
        guard picked.reduce(0, { $0 + $1.duration }) >= VoiceTuning.minTotalSeconds else { return nil }
        let vectors = try await steps.voiceEmbeddings(samples, spans: picked)
        guard vectors.count == picked.count else { return nil }
        return VoiceCentroid.make(zip(vectors, picked).map { ($0, $1.duration) })
    }
}

public enum FinalizePass {
    public static let batchSize = 16

    public static let whisperWorkers = 1

    public static let sampleRate = 16_000.0

    static func slice(_ samples: [Float], _ span: TimeSpan) -> [Float] {
        let start = max(0, min(samples.count, Int((span.start * sampleRate).rounded(.down))))
        let end = max(start, min(samples.count, Int((span.end * sampleRate).rounded(.up))))
        return Array(samples[start..<end])
    }

    public static func chunks(_ samples: [Float], steps: any FinalizeSteps) async throws(FinalizeFailure) -> [TimeSpan] {
        SpeechChunking.chunks(try await steps.speechSpans(samples))
    }

    public static func transcribe(
        _ samples: [Float], chunks: [TimeSpan], steps: any FinalizeSteps, language: MeetingLanguage = .japanese,
        isolation: isolated (any Actor)? = #isolation, progress: (Double) -> Void = { _ in }
    ) async throws(FinalizeFailure) -> [RecognizedText] {
        var texts: [RecognizedText] = []
        var start = 0
        while start < chunks.count {
            if Task.isCancelled { throw .cancelled }
            progress(Double(start) / Double(chunks.count))
            let end = min(chunks.count, start + batchSize)
            texts += try await steps.transcribe(samples, chunks: Array(chunks[start..<end]), language: language)
            start = end
        }
        return texts
    }
}

public enum DiarizationConfig {
    public static func offline(_ spec: DiarizationSpec) -> OfflineDiarizerConfig {
        var c = OfflineDiarizerConfig.default
        if let v = spec.values[.threshold] { c.clustering.threshold = v }
        if let v = spec.values[.fa] { c.clustering.warmStartFa = v }
        if let v = spec.values[.fb] { c.clustering.warmStartFb = v }
        if let v = spec.count(.speakers) { c.clustering.numSpeakers = v }
        if let v = spec.count(.minSpeakers) { c.clustering.minSpeakers = v }
        if let v = spec.count(.maxSpeakers) { c.clustering.maxSpeakers = v }
        if let v = spec.flag(.exclusive) { c.postProcessing.exclusiveSegments = v }
        if let v = spec.values[.gap] { c.postProcessing.minGapDurationSeconds = v }
        if let v = spec.flag(.zeroVoteReembed) { c.zeroVoteReembed.enabled = v }
        if let v = spec.values[.step] { c.segmentation.stepRatio = v }
        if let v = spec.values[.minSegment] { c.embedding.minSegmentDurationSeconds = v }
        if let v = spec.flag(.excludeOverlap) { c.embedding.excludeOverlap = v }
        return c
    }

    public static func online(_ spec: DiarizationSpec) -> DiarizerConfig {
        var c = DiarizerConfig.default
        if let v = spec.values[.threshold] { c.clusteringThreshold = Float(v) }
        if let v = spec.values[.minSpeech] { c.minSpeechDuration = Float(v) }
        if let v = spec.values[.minEmbeddingUpdate] { c.minEmbeddingUpdateDuration = Float(v) }
        if let v = spec.values[.chunkOverlap] { c.chunkOverlap = Float(v) }
        return c
    }
}

public actor LiveFinalizeSteps: FinalizeSteps {
    private static let log = AppLog.logger("LiveFinalizeSteps")
    public static let models: [MeetingModel] = [.vad, .diarizerOffline, .whisperTurbo, .whisperTokenizer]
    static let whisperModel = "large-v3-v20240930_turbo"
    static let whisperFolder = "openai_whisper-large-v3-v20240930_turbo"

    private let store: ModelStore
    private let wordTimestamps: Bool
    private let whisperWorkers: Int
    private var vad: VadManager?
    private var diarizerModels: OfflineDiarizerModels?
    private var whisper: WhisperKit?

    public init(modelRoot: URL, wordTimestamps: Bool = true, whisperWorkers: Int = FinalizePass.whisperWorkers) {
        store = ModelStore(root: modelRoot)
        self.wordTimestamps = wordTimestamps
        self.whisperWorkers = max(1, whisperWorkers)
    }

    private var fluid: URL { store.root.appendingPathComponent("fluidaudio", isDirectory: true) }
    private var whisperBase: URL { store.root.appendingPathComponent("whisperkit", isDirectory: true) }

    public func prepare() async throws(FinalizeFailure) {
        guard vad == nil || diarizerModels == nil || whisper == nil else { return }
        for model in Self.models where store.status(of: model) != .installed {
            Self.log.error("モデルが置かれていません: \(model.rawValue, privacy: .public)")
            throw .modelsMissing
        }
        ModelLoading.disableSDKDownloads()
        do {
            let vadModels = try await ModelHub.loadModels(.vad, modelNames: Array(ModelNames.VAD.requiredModels), directory: fluid)
            guard let model = vadModels[ModelNames.VAD.sileroVadFile] else { throw FinalizeFailure.modelLoad }
            vad = VadManager(vadModel: model)
            diarizerModels = try await OfflineDiarizerModels.load(from: fluid)
            let config = WhisperKitConfig(
                model: Self.whisperModel,
                downloadBase: whisperBase,
                modelFolder: store.directory(for: .whisperTurbo).appendingPathComponent(Self.whisperFolder).path,
                tokenizerFolder: whisperBase,
                verbose: false,
                load: true,
                download: false
            )
            whisper = try await WhisperKit(config)
        } catch {
            Self.log.error("モデルを読み込めません: \(String(describing: type(of: error)), privacy: .public)")
            throw .modelLoad
        }
    }

    public func prepareVoice() async throws(FinalizeFailure) {
        guard diarizerModels == nil else { return }
        guard store.status(of: .diarizerOffline) == .installed else { throw .modelsMissing }
        ModelLoading.disableSDKDownloads()
        do {
            diarizerModels = try await OfflineDiarizerModels.load(from: fluid)
        } catch {
            Self.log.error("声のモデルを読み込めません: \(String(describing: type(of: error)), privacy: .public)")
            throw .modelLoad
        }
    }

    public func voiceEmbeddings(_ samples: [Float], spans: [TimeSpan]) async throws(FinalizeFailure) -> [[Float]] {
        guard let diarizerModels else { throw .modelLoad }
        let duration = Double(samples.count) / FinalizePass.sampleRate
        let ranges = spans.compactMap { span -> Range<TimeInterval>? in
            let start = max(0, span.start), end = min(duration, span.end)
            return end > start ? start..<end : nil
        }
        guard ranges.count == spans.count, !ranges.isEmpty else { return [] }
        do {
            let embedder = OfflineDiarizerManager(config: .default)
            embedder.initialize(models: diarizerModels)
            return try await embedder.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: ranges)
        } catch {
            if Task.isCancelled { throw .cancelled }
            Self.log.error("声の特徴を取れません: \(String(describing: type(of: error)), privacy: .public)")
            throw .diarization
        }
    }

    public func readAudio(_ url: URL) async throws(FinalizeFailure) -> [Float] {
        do {
            return try AudioConverter().resampleAudioFile(url)
        } catch {
            throw .audioUnreadable
        }
    }

    public func speechSpans(_ samples: [Float]) async throws(FinalizeFailure) -> [TimeSpan] {
        guard let vad else { throw .modelLoad }
        let config = VadSegmentationConfig(maxSpeechDuration: SpeechChunking.maxSpanSeconds)
        do {
            return try await vad.segmentSpeech(samples, config: config).map { TimeSpan(start: $0.startTime, end: $0.endTime) }
        } catch {
            throw .transcription
        }
    }

    public func transcribe(_ samples: [Float], chunks: [TimeSpan], language: MeetingLanguage) async throws(FinalizeFailure) -> [RecognizedText] {
        guard let whisper else { throw .modelLoad }
        let options = DecodingOptions(language: language.code, detectLanguage: false, skipSpecialTokens: true, wordTimestamps: wordTimestamps, concurrentWorkerCount: whisperWorkers)
        let arrays = chunks.map { FinalizePass.slice(samples, $0) }
        FinalizeTrace.whisper(chunks, workers: whisperWorkers)
        let results = await whisper.transcribeWithResults(audioArrays: arrays, decodeOptions: options)
        var texts: [RecognizedText] = []
        for (chunk, result) in zip(chunks, results) {
            switch result {
            case .success(let parts):
                let found = parts.flatMap(\.segments).map { segment in
                    RecognizedText(
                        start: Double(segment.start), end: Double(segment.end), text: segment.text,
                        words: (segment.words ?? []).map { TimeSpan(start: Double($0.start), end: Double($0.end)) }
                    )
                }
                texts += FinalTranscript.place(found, in: chunk)
            case .failure(let error):
                if error is CancellationError || Task.isCancelled { throw .cancelled }
                Self.log.error("Whisper が塊を文字にできません: \(String(describing: type(of: error)), privacy: .public)")
                throw .transcription
            }
        }
        return texts
    }

    public func diarize(_ samples: [Float]) async throws(FinalizeFailure) -> [SpeakerSegment] {
        do {
            return try await diarize(samples, spec: try DiarizationSpec(DiarizationSpec.adoptedOffline))
        } catch let error as FinalizeFailure {
            throw error
        } catch {
            throw .diarization
        }
    }

    public func diarize(_ samples: [Float], spec: DiarizationSpec) async throws(FinalizeFailure) -> [SpeakerSegment] {
        guard let diarizerModels else { throw .modelLoad }
        FinalizeTrace.diarize(sampleCount: samples.count)
        do {
            let diarizer = OfflineDiarizerManager(config: DiarizationConfig.offline(spec))
            diarizer.initialize(models: diarizerModels)
            let prepared = try await diarizer.prepare(audio: samples)
            let result = try diarizer.cluster(prepared)
            return result.segments.map { SpeakerSegment(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
        } catch {
            throw .diarization
        }
    }
}

enum FinalizeTrace {
    private static let log = AppLog.logger("LiveFinalizeSteps")

    static func whisper(_ chunks: [TimeSpan], workers: Int) {
        let seconds = Int(chunks.reduce(0) { $0 + $1.duration })
        let from = Int(chunks.first?.start ?? 0)
        let memory = ProcessMemory.footprintMB()
        log.notice(
            "② の Whisper: 塊 \(chunks.count, privacy: .public)・\(from, privacy: .public) 秒から・計 \(seconds, privacy: .public) 秒・同時 \(workers, privacy: .public)・メモリ \(memory, privacy: .public) MB"
        )
    }

    static func diarize(sampleCount: Int) {
        let seconds = sampleCount / Int(FinalizePass.sampleRate)
        let memory = ProcessMemory.footprintMB()
        log.notice("② の話者分離: \(seconds, privacy: .public) 秒・メモリ \(memory, privacy: .public) MB")
    }
}

enum ProcessMemory {
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : -1
    }
}
