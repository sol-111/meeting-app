import AppLogging
import Foundation
import MeetingDomain
import TranscriptDomain
import TranscriptEngine

/// ② の待ち行列。1 本ずつ、録音中は始めない（docs/decisions/2026-11-11_meeting-advisor.md「同時実行」）
public actor FinalizeQueue {
    private static let log = AppLog.logger("FinalizeQueue")

    private let store: MeetingStore
    private let steps: any FinalizeSteps
    private let makeID: @Sendable () -> UUID
    private let now: @Sendable () -> Date
    /// ② が済んだ会議を知らせる
    private let onDone: @Sendable (String) -> Void
    private var waiting: [String] = []
    private var running: Task<Void, Never>?
    /// 走っている会議
    private var runningID: String?
    private var recording = false
    public nonisolated let updates: AsyncStream<FinalizeProgress>
    private let continuation: AsyncStream<FinalizeProgress>.Continuation

    public init(
        store: MeetingStore, steps: any FinalizeSteps, makeID: @escaping @Sendable () -> UUID = UUID.init,
        now: @escaping @Sendable () -> Date = Date.init,
        onDone: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.store = store
        self.steps = steps
        self.makeID = makeID
        self.now = now
        self.onDone = onDone
        (updates, continuation) = AsyncStream.makeStream(of: FinalizeProgress.self, bufferingPolicy: .bufferingNewest(64))
    }

    /// 待っている会議（走っているものは含まない）
    public var pending: [String] { waiting }
    public var isRunning: Bool { running != nil }
    /// 待っているか走っている（消す・音声を消すのを断る）
    public func isBusy(_ id: String) -> Bool { runningID == id || waiting.contains(id) }

    /// 待ちに入れる。待っている・走っている会議は入れ直さない
    public func enqueue(_ id: String) {
        guard !isBusy(id) else { return }
        waiting.append(id)
        mark(id, .pending)
        continuation.yield(FinalizeProgress(meetingID: id, step: .waiting, state: .pending))
        startNext()
    }

    /// 録音の開始・停止。録音中は次を始めない（走っているものは止めない）
    public func setRecording(_ value: Bool) {
        recording = value
        if !value { startNext() }
    }

    /// 案: 終了のときに、走っている ② が止まるのを待つ上限（モデルの処理が取り消しにすぐ応じないことがある）
    public static let cancelTimeout: Duration = .seconds(5)

    /// 走っている ② を止める（アプリの終了）。止めた会議は待ちに戻し、次の起動でやり直す。
    /// 止まるのを `timeout` まで待ち、過ぎたら待たずに戻る（記録は待ちに戻しておく）
    public func cancelAll(timeout: Duration = cancelTimeout) async {
        waiting.removeAll()
        guard let running else { return }
        running.cancel()
        let stopped = await Deadline.wait(timeout) { await running.value }
        if !stopped, let id = runningID {
            Self.log.warning("② が止まるのを待ちきれませんでした。待ちに戻して終えます")
            mark(id, .pending)
        }
    }

    /// 走り終わるまで待つ（テスト用）
    public func waitUntilIdle() async {
        while let running {
            await running.value
            if self.running == nil, waiting.isEmpty || recording { return }
            await Task.yield()
        }
    }

    /// 「自分の声を覚える」で録った音（16 kHz）から重心を作る。② が走っている・待っている間は断る
    public func enrollmentCentroid(_ samples: [Float]) async -> Result<VoiceCentroid, VoiceEnrollFailure> {
        guard running == nil, waiting.isEmpty else { return .failure(.busy) }
        let spans = VoiceEnrollment.spans(samples)
        guard spans.reduce(0, { $0 + $1.duration }) >= VoiceTuning.minTotalSeconds else { return .failure(.tooQuiet) }
        do throws(FinalizeFailure) {
            try await steps.prepareVoice()
            guard let centroid = try await VoiceExtraction.centroid(samples, spans: spans, steps: steps) else { return .failure(.tooQuiet) }
            return .success(centroid)
        } catch {
            Self.log.error("自分の声を覚えられません: \(error.rawValue, privacy: .public)")
            return .failure(error == .modelsMissing ? .modelsMissing : .failed)
        }
    }

    private func startNext() {
        guard running == nil, !recording, !waiting.isEmpty else { return }
        let id = waiting.removeFirst()
        runningID = id
        running = Task {
            let result = await BackgroundActivity.during("会議の確定版を作っています") { await self.process(id) }
            self.done(id, result)
        }
    }

    private func done(_ id: String, _ result: FinalizeState) {
        running = nil
        runningID = nil
        mark(id, result)
        continuation.yield(FinalizeProgress(meetingID: id, step: .writing, fraction: 1, state: result))
        if result == .done { onDone(id) }
        startNext()
    }

    private func mark(_ id: String, _ state: FinalizeState) {
        do {
            _ = try store.update(id) { $0.finalize = state }
        } catch {
            Self.log.error("② の状態を書けません: \(String(describing: type(of: error)), privacy: .public)・code \((error as NSError).code, privacy: .public)")
        }
    }

    private func report(_ id: String, _ step: FinalizeProgress.Step, _ fraction: Double = 0) {
        continuation.yield(FinalizeProgress(meetingID: id, step: step, fraction: fraction, state: .running))
    }

    /// 1 会議ぶん。結果は済んだ / 失敗 / 止めた（待ちに戻す）
    private func process(_ id: String) async -> FinalizeState {
        mark(id, .running)
        let meta: MeetingMeta
        do {
            meta = try store.meta(id)
        } catch {
            return .failed(.write)
        }
        do throws(FinalizeFailure) {
            report(id, .loadingModels)
            try await steps.prepare()
            var tracks: [FinalTranscript.Track] = []
            let voiceEnabled = store.voiceProfile().enabled
            var micVoice: [FinalizeVoices.MicSample] = []
            var roomVoice: FinalizeVoices.RoomTrack?
            let present = AudioTrack.allCases.filter { track in
                (try? store.url(id, track.file)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            }
            guard !present.isEmpty else { throw .audioMissing }
            for (index, track) in present.enumerated() {
                try check()
                let base = Double(index) / Double(max(1, present.count))
                let share = 1 / Double(max(1, present.count))
                let url: URL
                do { url = try store.url(id, track.file) } catch { throw .audioUnreadable }
                let samples = try await steps.readAudio(url)
                report(id, .detectingSpeech, base)
                let chunks = try await FinalizePass.chunks(samples, steps: steps)
                try check()
                let texts = try await FinalizePass.transcribe(samples, chunks: chunks, steps: steps, language: meta.setup.language) { done in
                    report(id, .transcribing, base + share * 0.8 * done)
                }
                let channel = track.channel(in: meta.setup.scene)
                var segments: [SpeakerSegment] = []
                if channel.isNumbered, !texts.isEmpty {
                    try check()
                    report(id, .diarizing, base + share * 0.8)
                    segments = try await steps.diarize(samples)
                }
                let built = FinalTranscript.Track(channel: channel, texts: texts, segments: segments)
                if voiceEnabled, !texts.isEmpty {
                    if channel == .me {
                        micVoice = try await FinalizeVoices.micSamples(samples, texts: texts, steps: steps)
                    } else if VoiceSelfNaming.isTarget(channel), !segments.isEmpty {
                        roomVoice = FinalizeVoices.RoomTrack(
                            track: built, centroids: try await FinalizeVoices.roomCentroids(samples, segments: segments, steps: steps)
                        )
                    }
                }
                tracks.append(built)
            }
            try check()
            report(id, .writing, 0.95)
            let utterances = FinalTranscript.removingEcho(FinalTranscript.build(tracks, makeID: makeID))
            let jsonl = try Self.lines(utterances)
            let named = FinalizeVoices.apply(id: id, meta: meta, room: roomVoice, mic: micVoice, utterances: utterances, store: store, now: now())
            do {
                try store.write(Data(jsonl.utf8), to: id, .transcript)
                let corrected = store.glossaryReplace(for: meta.setup.tags).apply(utterances)
                try store.write(Data(TranscriptLog.minutesText(corrected, naming: .final, names: named.speakerNames).utf8), to: id, .transcriptText)
            } catch {
                throw .write
            }
            do {
                try store.deleteAudio(id)
            } catch {
                // 確定版は書けたので済んだことにする。音声が残るだけ
                Self.log.error("② のあと音声を消せません")
            }
            Self.log.info("② が済みました（発言 \(utterances.count, privacy: .public)）")
            return .done
        } catch {
            // 取り消し（アプリの終了）で段が別の失敗を投げることがある。取り消されていれば失敗にせず待ちに戻す
            if error == .cancelled || Task.isCancelled {
                Self.log.info("② を止めました。次の起動でやり直します")
                return .pending
            }
            Self.log.error("② が失敗しました: \(error.rawValue, privacy: .public)")
            return .failed(error)
        }
    }

    private func check() throws(FinalizeFailure) {
        if Task.isCancelled { throw .cancelled }
    }

    static func lines(_ utterances: [Utterance]) throws(FinalizeFailure) -> String {
        do {
            return try utterances.map(TranscriptLog.line).map { $0 + "\n" }.joined()
        } catch {
            throw .write
        }
    }
}
