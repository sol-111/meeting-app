import AppKit
import AppLogging
@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
import Synchronization
import TranscriptDomain
import TranscriptEngine

public actor MeetingCoordinator {
    private static let log = AppLog.logger("MeetingCoordinator")
    static let recognitionRestarts = 3

    public struct Environment: Sendable {
        public var store: MeetingStore
        public var now: @Sendable () -> Date
        public var hostNow: @Sendable () -> UInt64
        public var makeSource: @Sendable (AudioTrack, MicrophoneChoice) -> any AudioSource
        public var recognize: Recognize
        public var tick: @Sendable () async throws -> Void
        public var resolveClaude: @Sendable () -> (path: String, environment: [String: String])?
        public var homeDirectory: String
        public var advisorProcess: AdvisorProcess
        public var finalizeSteps: any FinalizeSteps
        public var drainTimeout: Duration
        public var models: ModelProvisioning
        public var chatTimeout: Duration?
        public var translator: MeetingTranslator
        public var freeBytes: @Sendable (MeetingStore) -> Int64?
        public var outputLooksHFP: @Sendable () -> Bool

        public init(
            store: MeetingStore,
            now: @escaping @Sendable () -> Date = Date.init,
            hostNow: @escaping @Sendable () -> UInt64 = HostClock.now,
            makeSource: @escaping @Sendable (AudioTrack, MicrophoneChoice) -> any AudioSource,
            recognize: @escaping Recognize,
            tick: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
            resolveClaude: @escaping @Sendable () -> (path: String, environment: [String: String])?,
            homeDirectory: String,
            advisorProcess: @escaping AdvisorProcess,
            finalizeSteps: any FinalizeSteps,
            drainTimeout: Duration = MeetingCoordinator.recognitionDrainTimeout,
            models: ModelProvisioning = ModelProvisioning(ready: { false }, install: { _ throws(ModelInstallFailure) in throw .other }),
            chatTimeout: Duration? = nil,
            translator: MeetingTranslator = .unavailable,
            freeBytes: @escaping @Sendable (MeetingStore) -> Int64? = { $0.freeBytes() },
            outputLooksHFP: @escaping @Sendable () -> Bool = MeetingCoordinator.liveOutputLooksHFP
        ) {
            self.store = store
            self.now = now
            self.hostNow = hostNow
            self.makeSource = makeSource
            self.recognize = recognize
            self.tick = tick
            self.resolveClaude = resolveClaude
            self.homeDirectory = homeDirectory
            self.advisorProcess = advisorProcess
            self.finalizeSteps = finalizeSteps
            self.drainTimeout = drainTimeout
            self.models = models
            self.chatTimeout = chatTimeout
            self.translator = translator
            self.freeBytes = freeBytes
            self.outputLooksHFP = outputLooksHFP
        }
    }

    private struct Recording {
        var meta: MeetingMeta
        var startedAt: Date
        var startHostSeconds: Double
        var recorders: [AudioTrack: ChannelRecorder]
        var sources: [AudioTrack: any AudioSource]
        var recognition: [Task<Void, Never>]
        var ticker: Task<Void, Never>?
        var continuation: AsyncStream<MeetingEvent>.Continuation
        var echo = EchoGate()
        var watchdog: RecordingWatchdog
        var remoteSilence: RemoteSilenceWatch
        var checkpoint: RecordingCheckpoint
        var health: HealthWatch
        var disk = DiskSpaceWatch()
        var published: [Utterance] = []
        var glossary = GlossaryReplace([])
        var glossaryTerms: [String] = []
        var finalLags: [Double] = []
        var translationFeed: AsyncStream<Utterance>.Continuation?
        var translationPump: Task<Void, Never>?
        var cutters: [AudioTrack: PartialCutter] = [:]
        var liveChatSpentUSD = 0.0
        var transcriptWriteReported = false
        var writeReported: Set<AudioTrack> = []
        var stopping = false
    }

    public static let voiceThresholdDBFS: Float = -50
    static let eventBuffering = 512
    public static let recognitionDrainTimeout: Duration = .seconds(10)

    private let env: Environment
    private var current: Recording?
    private var starting = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var stopTask: Task<Void, Never>?
    private var stoppingID: String?
    private var deleting: Set<String> = []
    private var checkingSound = false
    private var detailTranslations: [String: Task<Result<[UUID: String], TranslationFailure>, Never>] = [:]
    private var microphone: MicrophoneStatus?
    var pendingStopsWhileStarting: Int { startWaiters.count }
    var isStopInProgress: Bool { stopTask != nil }
    private nonisolated let io = LiveIO()
    public nonisolated let finalizer: FinalizeQueue
    /// 録音中か（主スレッドの見張りがロックを待たずに読む）
    private nonisolated let recordingState = Mutex(false)
    public nonisolated let chat: MeetingChatEngine
    public nonisolated let searchIndex: MeetingSearchIndex

    public init(environment: Environment) {
        env = environment
        chat = MeetingChatEngine(store: environment.store, context: ClaudeContext(
            resolveClaude: environment.resolveClaude,
            homeDirectory: environment.homeDirectory,
            process: environment.advisorProcess,
            now: environment.now,
            timeout: environment.chatTimeout
        ))
        searchIndex = MeetingSearchIndex(store: environment.store)
        finalizer = FinalizeQueue(store: environment.store, steps: environment.finalizeSteps)
    }

    public nonisolated var isRecording: Bool { recordingState.withLock { $0 } }

    public func start(_ setup: MeetingSetup) async throws(StartFailure) -> AsyncStream<MeetingEvent> {
        guard current == nil, !starting, stopTask == nil, !checkingSound else { throw .alreadyRecording }
        starting = true
        defer {
            starting = false
            let waiters = startWaiters
            startWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        if let free = env.freeBytes(env.store), !DiskSpaceRule.allowsStart(freeBytes: free) { throw .diskSpace(free) }
        let startedAt = env.now()
        let meta: MeetingMeta
        do {
            meta = try env.store.create(setup: setup, at: startedAt)
        } catch {
            throw .storage
        }
        microphone = nil
        do {
            try env.store.updatePreferences {
                $0.microphone = setup.microphone
                $0.language = setup.language
                $0.translate = setup.translate
            }
        } catch {
            Self.log.error("開始の選択を残せません（次の会議は前の選択で始まります）")
        }
        await finalizer.setRecording(true)
        recordingState.withLock { $0 = true }

        let (stream, continuation) = AsyncStream.makeStream(of: MeetingEvent.self, bufferingPolicy: .bufferingNewest(Self.eventBuffering))
        let startHost = HostClock.seconds(env.hostNow())
        var recorders: [AudioTrack: ChannelRecorder] = [:]
        do {
            for track in AudioTrack.tracks(for: setup.scene) {
                recorders[track] = try ChannelRecorder(track: track, fileURL: env.store.url(meta.id, track.file), reporter: reporter(track))
            }
        } catch {
            await abandon(meta.id, recorders: Array(recorders.values))
            throw .storage
        }
        var sources: [AudioTrack: any AudioSource] = [:]
        var problems: [MeetingProblem] = []
        for track in AudioTrack.tracks(for: setup.scene) {
            guard let recorder = recorders[track] else { continue }
            let source = env.makeSource(track, setup.microphone)
            let (sourceEvents, sourceFeed) = AsyncStream.makeStream(of: AudioSourceEvent.self)
            Task { [weak self] in
                for await event in sourceEvents {
                    await self?.sourceEvent(track, event)
                }
            }
            do {
                try await source.start(
                    deliver: { buffer, host in recorder.append(buffer, startSeconds: HostClock.seconds(host) - startHost) },
                    event: { event in sourceFeed.yield(event) }
                )
                sources[track] = source
            } catch {
                if track == .mic {
                    for started in sources.values { started.stop() }
                    await abandon(meta.id, recorders: Array(recorders.values))
                    throw error
                }
                recorder.close()
                recorders[track] = nil
                if let url = try? env.store.url(meta.id, track.file) { MeetingStore.removeQuietly(url) }
                problems.append(.remoteUnavailable)
            }
        }

        var recording = Recording(
            meta: meta,
            startedAt: startedAt,
            startHostSeconds: startHost,
            recorders: recorders,
            sources: sources,
            recognition: [],
            continuation: continuation,
            watchdog: RecordingWatchdog(startedAt: startedAt),
            remoteSilence: RemoteSilenceWatch(startedAt: startedAt),
            checkpoint: RecordingCheckpoint(startedAt: startedAt),
            health: HealthWatch(startedAt: startedAt)
        )
        let glossaryEntries = env.store.glossaryEntries(for: setup.tags)
        recording.glossary = GlossaryReplace(glossaryEntries)
        recording.glossaryTerms = glossaryEntries.map(\.term)
        let recognitionContext = RecognitionContext(language: setup.language, terms: Array(glossaryEntries.map(\.term).prefix(Glossary.recognitionLimit)))
        if setup.translate {
            await startTranslation(meta: meta, continuation: continuation, in: &recording)
        }
        let recognize = env.recognize
        for (track, recorder) in recorders {
            recording.recognition.append(Task { [weak self] in
                var input = recorder.recognition
                for attempt in 0...Self.recognitionRestarts {
                    do {
                        for try await update in recognize(input, recognitionContext) {
                            await self?.recognized(track, update)
                        }
                        return
                    } catch is CancellationError {
                        return
                    } catch {
                        if Task.isCancelled { return }
                        let code = (error as NSError).code
                        Self.log.error("認識が止まりました: \(track.rawValue, privacy: .public)（\(String(describing: type(of: error)), privacy: .public)・code \(code, privacy: .public)・\(attempt + 1, privacy: .public) 回目）")
                        guard attempt < Self.recognitionRestarts else { break }
                        input = recorder.reopenRecognition()
                    }
                }
                await self?.problem(.recognitionFailed(track))
            })
        }
        let tick = env.tick
        recording.ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await tick() } catch { return }
                await self?.onTick()
            }
        }
        current = recording
        io.set(meetingID: meta.id, sources: Array(sources.values), recorders: Array(recorders.values))
        let id = meta.id
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.stop(.user, meetingID: id) }
        }
        continuation.yield(.started(meta))
        if let microphone { continuation.yield(.microphone(microphone)) }
        for p in problems { continuation.yield(.problem(p)) }
        Self.log.info("録音を始めました（\(setup.scene.rawValue, privacy: .public)・経路 \(recorders.count, privacy: .public)）")
        return stream
    }

    public func stop(_ reason: StopReason) async {
        await stop(reason, meetingID: nil)
    }

    public static func liveOutputLooksHFP() -> Bool {
        AudioDevices.outputLooksHFP()
    }

    /// 本番と同じ口で数秒開いて録れるかを確かめる。録音・取り込みの途中と、確かめている途中は nil
    public func soundCheck(_ setup: MeetingSetup, seconds: TimeInterval = SoundCheck.seconds) async -> SoundCheck.Report? {
        guard current == nil, !starting, stopTask == nil, !checkingSound else { return nil }
        checkingSound = true
        defer { checkingSound = false }
        var started: [any AudioSource] = []
        var probes: [AudioTrack: SoundProbe] = [:]
        var micFailure: StartFailure?
        var remoteFailed = false
        for track in AudioTrack.tracks(for: setup.scene) {
            let source = env.makeSource(track, setup.microphone)
            let probe = SoundProbe()
            do {
                try await source.start(deliver: { buffer, _ in probe.add(buffer) }, event: { probe.note($0) })
                started.append(source)
                probes[track] = probe
            } catch {
                if track == .mic { micFailure = error } else { remoteFailed = true }
            }
        }
        let begin = env.now()
        if !started.isEmpty {
            while env.now().timeIntervalSince(begin) < seconds {
                do { try await env.tick() } catch { break }
            }
        }
        let measured = env.now().timeIntervalSince(begin)
        for source in started { source.stop() }
        let microphone: SoundCheck.MicrophoneOutcome = micFailure.map(SoundCheck.MicrophoneOutcome.failed)
            ?? probes[.mic].map { .opened($0.track, $0.microphone) } ?? .failed(.microphoneUnavailable)
        let remote: SoundCheck.RemoteOutcome = !setup.scene.capturesRemote ? .notNeeded
            : remoteFailed ? .failed : probes[.remote].map { .opened($0.track) } ?? .failed
        let report = SoundCheck.judge(SoundCheck.Facts(
            seconds: measured, microphone: microphone, remote: remote, outputLooksHFP: env.outputLooksHFP(),
            freeBytes: env.freeBytes(env.store), claudeFound: env.resolveClaude() != nil, modelsReady: env.models.ready()
        ))
        for item in report.items {
            Self.log.info("音を確かめる: \(String(describing: item.result), privacy: .public) \(String(describing: item.finding), privacy: .public)")
        }
        return report
    }

    func stop(_ reason: StopReason, meetingID: String?) async {
        if starting {
            await withCheckedContinuation { startWaiters.append($0) }
        }
        if let stopTask {
            await stopTask.value
            return
        }
        guard let started = current, !started.stopping else { return }
        if let meetingID, started.meta.id != meetingID { return }
        let task = Task { await self.performStop(reason) }
        stopTask = task
        await task.value
    }

    private func performStop(_ reason: StopReason) async {
        defer {
            stopTask = nil
            stoppingID = nil
        }
        guard let started = current else { return }
        stoppingID = started.meta.id
        current?.stopping = true
        let recording = started
        io.clear()
        for source in recording.sources.values { source.stop() }
        for recorder in recording.recorders.values { recorder.close() }
        recording.ticker?.cancel()
        let tasks = recording.recognition
        let drained = await Deadline.wait(env.drainTimeout) {
            for task in tasks { await task.value }
        }
        if !drained {
            Self.log.warning("認識の仕上げが長引いたので止めました")
            for task in tasks { task.cancel() }
        }
        guard var recording = current else { return }
        current = nil
        let released = recording.echo.release(now: .infinity, flush: true)
        for u in released.kept { publish(u, in: &recording) }
        recording.translationFeed?.finish()
        if let pump = recording.translationPump, !(await Deadline.wait(env.drainTimeout) { await pump.value }) {
            Self.log.warning("訳の仕上げが長引いたので止めました")
            pump.cancel()
        }

        let endedAt = env.now()
        let id = recording.meta.id
        do {
            _ = try env.store.update(id) { meta in
                meta.endedAt = endedAt
                meta.finalize = .pending
            }
            try env.store.write(Data(TranscriptLog.minutesText(recording.glossary.apply(recording.published), naming: .live).utf8), to: id, .transcriptText)
        } catch {
            Self.log.error("録音の終わりを書けません: \(String(describing: type(of: error)), privacy: .public)")
        }
        recordingState.withLock { $0 = false }
        recording.continuation.yield(.stopped(reason))
        recording.continuation.finish()
        Self.log.info("録音を止めました（\(reason.rawValue, privacy: .public)・発言 \(recording.published.count, privacy: .public)）")
        for (track, recorder) in recording.recorders {
            Self.log.info("経路 \(track.rawValue, privacy: .public): 書いた \(recorder.secondsWritten, format: .fixed(precision: 1), privacy: .public) 秒・認識へ渡せず捨てた \(recorder.droppedChunks, privacy: .public) 回・頭を削った \(recorder.trimmedFrames, privacy: .public) 標本・時計の戻り \(recorder.backwardJumps, privacy: .public) 回・書き込みの失敗 \(recorder.writeFailures, privacy: .public) 回")
        }
        if let lag = RecognitionLag(recording.finalLags) {
            Self.log.info("① の確定の遅れ: \(lag.count, privacy: .public) 件・中央値 \(lag.median, format: .fixed(precision: 1), privacy: .public) 秒・最大 \(lag.max, format: .fixed(precision: 1), privacy: .public) 秒")
        }
        await finalizer.enqueue(id)
        await finalizer.setRecording(false)
    }

    public func continueRecording() {
        current?.watchdog.continueRecording(now: env.now())
    }

    public func meetings() -> [MeetingSummary] {
        env.store.list()
    }

    private func isLocked(_ id: String) -> Bool {
        current?.meta.id == id || stoppingID == id || deleting.contains(id)
    }

    public func moveToTrash(_ id: String) async throws {
        do {
            try await delete(id)
        } catch .trashUnavailable {
            throw MeetingDeleteRefusal.trashUnavailable
        }
    }

    public func delete(_ id: String, permanently: Bool = false) async throws(MeetingStore.Failure) {
        guard !isLocked(id) else { throw .busy }
        deleting.insert(id)
        defer { deleting.remove(id) }
        if let translating = detailTranslations[id] {
            translating.cancel()
            _ = await translating.value
        }
        guard await chat.hold(id) else { throw .busy }
        let result: Result<Void, MeetingStore.Failure>
        if await finalizer.isBusy(id) {
            result = .failure(.busy)
        } else {
            do throws(MeetingStore.Failure) {
                try env.store.delete(id, permanently: permanently)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        await chat.release(id)
        try result.get()
    }

    public func transcript(_ id: String) -> [Utterance] {
        do {
            return try glossaryReplace(id).apply(env.store.transcript(id))
        } catch {
            Self.log.error("書き起こしを読めません")
            return []
        }
    }

    public func setSpeakerNames(_ id: String, _ names: SpeakerNames) async throws(MeetingStore.Failure) {
        guard !isLocked(id), await !finalizer.isBusy(id), !isLocked(id) else { throw .busy }
        try writeSpeakerNames(id, names)
    }

    private func writeSpeakerNames(_ id: String, _ names: SpeakerNames) throws(MeetingStore.Failure) {
        let before = try env.store.meta(id)
        let outcome = VoiceSelfNaming.apply(old: before.speakerNames, new: names, automatic: before.voiceSelf)
        let meta = try env.store.update(id) {
            $0.speakerNames = names
            $0.voiceSelf = outcome.automatic
        }
        try env.store.writeTranscriptText(meta)
        learnVoice(id, outcome)
    }

    /// 人が「自分」と名付けた話者の声を覚える。自動の「自分」を外したら、作り直しても付けない印を残す
    private func learnVoice(_ id: String, _ outcome: VoiceSelfNaming.Outcome) {
        guard outcome.rejected || !outcome.learn.isEmpty, var voices = env.store.meetingVoices(id) else { return }
        if outcome.rejected {
            voices.rejected = true
            do { try env.store.writeMeetingVoices(id, voices) } catch { Self.log.error("自分ではない印を書けません") }
            Self.log.notice("自動で付けた「自分」が外されました")
        }
        guard env.store.voiceProfile().enabled else { return }
        for label in outcome.learn {
            guard let centroid = voices.centroid(for: label) else { continue }
            do {
                try env.store.updateVoiceProfile { $0.learn(centroid, at: env.now()) }
                Self.log.notice("名前を付けた話者から自分の声を覚えました: \(Int(centroid.seconds), privacy: .public) 秒")
            } catch {
                Self.log.error("覚えた声を書けません")
            }
        }
    }

    public func voiceStatus() -> VoiceStatus {
        VoiceStatus(env.store.voiceProfile())
    }

    public func setVoiceMatching(_ on: Bool) throws(MeetingStore.Failure) -> VoiceStatus {
        VoiceStatus(try env.store.updateVoiceProfile { $0.enabled = on })
    }

    /// 覚えた声を消す（見分ける設定は残す）
    public func clearVoice() throws(MeetingStore.Failure) -> VoiceStatus {
        VoiceStatus(try env.store.updateVoiceProfile { $0.voice = nil })
    }

    /// 選んでいるマイクで `seconds` 秒録って、自分の声を覚える。音は覚えたら捨てる
    public func enrollVoice(
        seconds: TimeInterval = VoiceEnrollment.seconds, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async -> Result<VoiceStatus, VoiceEnrollFailure> {
        guard current == nil, !starting, stopTask == nil, !checkingSound else { return .failure(.busy) }
        checkingSound = true
        defer { checkingSound = false }
        let source = env.makeSource(.mic, env.store.preferences().microphone)
        let collector = VoiceCollector()
        do {
            try await source.start(deliver: { buffer, _ in collector.add(buffer) }, event: { _ in })
        } catch {
            return .failure(.microphone)
        }
        let begin = env.now()
        while env.now().timeIntervalSince(begin) < seconds {
            progress(min(1, env.now().timeIntervalSince(begin) / seconds))
            do { try await env.tick() } catch { break }
        }
        source.stop()
        progress(1)
        let samples = collector.samples16k()
        guard !samples.isEmpty else { return .failure(.microphone) }
        switch await finalizer.enrollmentCentroid(samples) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let centroid):
            do {
                let profile = try env.store.updateVoiceProfile { $0.learn(centroid, at: env.now()) }
                Self.log.notice("「自分の声を覚える」で覚えました: \(Int(centroid.seconds), privacy: .public) 秒")
                return .success(VoiceStatus(profile))
            } catch {
                return .failure(.failed)
            }
        }
    }

    public func detail(_ id: String) -> MeetingDetailData {
        var names = SpeakerNames()
        var tags: [String] = []
        var setup = MeetingSetup(scene: .web)
        do {
            let meta = try env.store.meta(id)
            names = meta.speakerNames
            tags = meta.setup.tags
            setup = meta.setup
        } catch {
            Self.log.error("会議の記録を読めません")
        }
        let source = env.store.currentSource(id)
        var edited = TranscriptEdits.Applied(utterances: [])
        do {
            edited = try env.store.editedTranscript(id, source: source)
        } catch {
            Self.log.error("書き起こしを読めません")
        }
        let utterances = edited.utterances
        var editsUpdatedAt: Date?
        do {
            editsUpdatedAt = try env.store.transcriptEdits(id).updatedAt
        } catch {
            Self.log.error("文字起こしの直しを読めません")
        }
        return MeetingDetailData(
            meetingID: id, lines: LineNumbering.numbered(env.store.glossaryReplace(for: tags).apply(utterances)), naming: source.naming, names: names,
            language: setup.language, translates: setup.translate, translations: env.store.translations(id, source: source),
            editedLines: edited.edited, unanchoredEdits: edited.unanchored, editsUpdatedAt: editsUpdatedAt
        )
    }

    public func editTranscript(_ id: String, _ change: TranscriptChange) async throws(TranscriptEditRefusal) -> MeetingDetailData {
        guard !isLocked(id), await !finalizer.isBusy(id), !isLocked(id) else { throw .busy }
        try writeTranscriptEdit(id, change)
        return detail(id)
    }

    private func writeTranscriptEdit(_ id: String, _ change: TranscriptChange) throws(TranscriptEditRefusal) {
        let meta: MeetingMeta
        let raw: [Utterance]
        var edits: TranscriptEdits
        do {
            meta = try env.store.meta(id)
            raw = try env.store.rawTranscript(id, source: env.store.currentSource(id))
        } catch {
            Self.log.error("直す文字起こしを読めません")
            throw .notFound
        }
        do {
            edits = try env.store.transcriptEdits(id)
        } catch {
            Self.log.error("文字起こしの直しを読めないので、直す操作を断ります")
            throw .unreadable
        }
        try edits.apply(change, to: raw, at: env.now())
        do {
            try env.store.writeTranscriptEdits(id, edits)
        } catch {
            throw .write
        }
        do {
            try env.store.writeTranscriptText(meta)
        } catch {
            Self.log.error("直したあとの transcript.txt を書けません")
        }
    }

    static let translationBatch = 32

    public nonisolated func translationReadiness(_ language: MeetingLanguage) async -> TranslationReadiness {
        await env.translator.readiness(language)
    }

    public func translateDetail(_ id: String) async throws(TranslationFailure) -> [UUID: String] {
        guard !deleting.contains(id) else { throw .notFound }
        if let stopTask, stoppingID == id || current?.meta.id == id { await stopTask.value }
        if current?.meta.id == id || stoppingID == id { return env.store.translations(id, source: detailSource(id)) }
        guard !deleting.contains(id) else { throw .notFound }
        let previous = detailTranslations[id]
        let run = Task { () -> Result<[UUID: String], TranslationFailure> in
            _ = await previous?.value
            return await self.runDetailTranslation(id)
        }
        detailTranslations[id] = run
        let result = await withTaskCancellationHandler { await run.value } onCancel: { run.cancel() }
        if detailTranslations[id] == run { detailTranslations[id] = nil }
        return try result.get()
    }

    private func detailSource(_ id: String) -> TranscriptSource {
        env.store.currentSource(id)
    }

    private func detailTranslationStopped(_ id: String) -> Bool {
        Task.isCancelled || deleting.contains(id)
    }

    private func runDetailTranslation(_ id: String) async -> Result<[UUID: String], TranslationFailure> {
        guard !detailTranslationStopped(id) else { return .failure(.cancelled) }
        let meta: MeetingMeta
        do {
            meta = try env.store.meta(id)
        } catch {
            return .failure(.notFound)
        }
        let source = detailSource(id)
        let utterances: [Utterance]
        do {
            utterances = env.store.glossaryReplace(for: meta.setup.tags).apply(try env.store.transcript(id, source: source))
        } catch {
            Self.log.error("訳す書き起こしを読めません")
            return .failure(.notFound)
        }
        var translations = env.store.translations(id, source: source)
        let missing = TranslationLog.missing(LineNumbering.numbered(utterances).map(\.utterance), translated: translations)
        guard !missing.isEmpty else { return .success(translations) }
        switch await env.translator.readiness(meta.setup.language) {
        case .installed: break
        case .needsDownload: return .failure(.notInstalled)
        case .unsupported: return .failure(.unsupported)
        }
        var start = 0
        while start < missing.count {
            guard !detailTranslationStopped(id) else { return .failure(.cancelled) }
            let batch = Array(missing[start..<min(missing.count, start + Self.translationBatch)])
            let texts: [String]
            do {
                texts = try await env.translator.translate(batch.map(\.text), meta.setup.language)
            } catch {
                return .failure(detailTranslationStopped(id) ? .cancelled : error)
            }
            guard !detailTranslationStopped(id) else { return .failure(.cancelled) }
            let lines = TranslationLog.pair(batch, texts)
            do {
                try env.store.appendLines(lines.map(TranslationLog.line), to: id, source.translationFile)
            } catch {
                Self.log.error("訳を書けません: \(String(describing: type(of: error)), privacy: .public)")
                return .failure(.write)
            }
            for line in lines { translations[line.id] = line.text }
            start += Self.translationBatch
        }
        return .success(translations)
    }

    public nonisolated func search(_ query: MeetingSearchQuery) async -> [MeetingSearchHit] {
        await searchIndex.search(query, now: env.now())
    }

    public nonisolated func chatHistory(_ id: String) async -> [ChatTurn] {
        await chat.history(id)
    }

    public func ask(_ id: String, question: String) async throws(ChatFailure) -> ChatTurn {
        guard env.store.exists(id, .meta), !deleting.contains(id) else { throw .notFound }
        if let recording = current, recording.meta.id == id, !recording.stopping {
            return try await askDuringRecording(recording, question: question)
        }
        guard current?.meta.id != id, stoppingID != id else { throw .stopping }
        guard await !finalizer.isBusy(id) else { throw .finalizing }
        guard !isLocked(id) else { throw .stopping }
        return try await chat.ask(id, question: question)
    }

    private func askDuringRecording(_ recording: Recording, question: String) async throws(ChatFailure) -> ChatTurn {
        let id = recording.meta.id
        let material = LiveChatMaterial(
            meta: recording.meta,
            utterances: recording.glossary.apply(recording.published),
            glossary: recording.glossaryTerms
        )
        return try await chat.askLive(id, question: question, material: material) { [weak self] usd in
            await self?.noteLiveChatCost(id, usd)
        }
    }

    private func noteLiveChatCost(_ id: String, _ usd: Double) async {
        guard var recording = current, recording.meta.id == id else { return }
        recording.liveChatSpentUSD += usd
        current = recording
    }

    public nonisolated func clearChat(_ id: String) async throws(ChatFailure) {
        try await chat.clear(id)
    }

    public func refinalize(_ id: String) async {
        guard !isLocked(id) else {
            Self.log.warning("録音中・止めている途中・消している途中の会議の ② はやり直しません")
            return
        }
        await finalizer.enqueue(id)
    }

    public func discardAudio(_ id: String) async throws(MeetingStore.Failure) {
        guard !isLocked(id), await !finalizer.isBusy(id), !isLocked(id) else { throw .busy }
        try env.store.deleteAudio(id)
    }

    public func unfinished() async -> [MeetingSummary] {
        var result: [MeetingSummary] = []
        let meetings = env.store.list()
        for summary in meetings where summary.lostAudioBeforeFinalize && !isLocked(summary.id) {
            guard await !finalizer.isBusy(summary.id), !isLocked(summary.id) else { continue }
            do {
                _ = try env.store.update(summary.id) { meta in
                    if let fixed = meta.recovered(audioSeconds: nil) { meta = fixed }
                    meta.finalize = .failed(.audioMissing)
                }
                Self.log.info("② の前に音声が無くなった会議を、① の文字起こしで読めるようにしました")
            } catch {
                Self.log.error("② の前に音声が無くなった会議の記録を直せません")
            }
        }
        for var summary in meetings where summary.needsFinalize && !isLocked(summary.id) {
            guard await !finalizer.isBusy(summary.id), !isLocked(summary.id) else { continue }
            let seconds = summary.meta.endedAt == nil ? env.store.audioSeconds(summary.id) : nil
            if summary.meta.recovered(audioSeconds: seconds) != nil {
                do {
                    summary.meta = try env.store.update(summary.id) { meta in
                        if let fixed = meta.recovered(audioSeconds: seconds) { meta = fixed }
                    }
                    Self.log.info("閉じずに終わった会議の記録を直しました")
                } catch {
                    Self.log.error("閉じずに終わった会議の記録を直せません")
                }
            }
            if summary.meta.finalize == .pending {
                Self.log.info("前の起動で済まなかった ② を待ちに戻しました")
                await finalizer.enqueue(summary.id)
                continue
            }
            result.append(summary)
        }
        return result
    }

    public func applyAudioRetention() async -> AudioRetentionReport {
        let meetings = env.store.list()
        var excluded = Set<String>()
        if let id = current?.meta.id { excluded.insert(id) }
        if let stoppingID { excluded.insert(stoppingID) }
        excluded.formUnion(deleting)
        for summary in meetings where await finalizer.isBusy(summary.id) { excluded.insert(summary.id) }
        let now = env.now()
        let plan = AudioRetention.plan(meetings, now: now, excluding: excluded)
        for id in plan.newlyNoticed {
            do {
                _ = try env.store.update(id) { $0.audioNoticeAt = now }
            } catch {
                Self.log.error("音声を消す案内の時刻を書けません")
            }
        }
        var deleted: [String] = []
        for id in plan.delete {
            if isLocked(id) { continue }
            if await finalizer.isBusy(id) { continue }
            if isLocked(id) { continue }
            do {
                try env.store.deleteAudio(id)
                deleted.append(id)
            } catch {
                Self.log.error("期限を過ぎた音声を消せません")
            }
        }
        if !deleted.isEmpty { Self.log.info("期限を過ぎた音声を消しました（\(deleted.count, privacy: .public) 件）") }
        return AudioRetentionReport(expiring: plan.expiring, deleted: deleted)
    }

    public nonisolated func modelsReady() -> Bool {
        env.models.ready()
    }

    public nonisolated func installModels() -> AsyncStream<ModelInstallProgress> {
        let (stream, continuation) = AsyncStream.makeStream(of: ModelInstallProgress.self, bufferingPolicy: .bufferingNewest(16))
        let models = env.models
        let task = Task {
            do throws(ModelInstallFailure) {
                try await models.install { continuation.yield($0) }
                continuation.yield(.finished)
            } catch {
                if !Task.isCancelled {
                    Self.log.error("モデルを置けません: \(error.rawValue, privacy: .public)")
                    continuation.yield(.failed(error))
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public nonisolated func customTags() -> [String] {
        env.store.customTags()
    }

    public nonisolated func addTag(_ name: String) throws(MeetingStore.Failure) -> [String] {
        try env.store.addTag(name)
    }

    public nonisolated func preferences() -> MeetingPreferences {
        env.store.preferences()
    }

    public func saveDetection(_ settings: MeetingDetectionSettings) throws(MeetingStore.Failure) {
        try env.store.updatePreferences { $0.detection = settings }
    }

    public func saveHotkeys(_ settings: HotkeySettings) throws(MeetingStore.Failure) {
        try env.store.updatePreferences { $0.hotkeys = settings }
    }

    public func saveFloatingWhileRecording(_ on: Bool) throws(MeetingStore.Failure) {
        try env.store.updatePreferences { $0.floatingWhileRecording = on }
    }

    /// 自分の名前を変え、できている `transcript.txt` を新しい名前で書き直す。録音中・止めている途中・確定版を作っている会議は飛ばす
    /// （それらは確定版ができたときに書く）。書き直した数を返す
    public func saveSelfName(_ name: String?) async throws(MeetingStore.Failure) -> Int {
        let next = name.flatMap(SpeakerNames.normalize)
        try env.store.updatePreferences { $0.selfName = next }
        var written = 0
        var skipped = 0
        for summary in env.store.list() where env.store.exists(summary.id, .transcriptText) {
            let busy = await finalizer.isBusy(summary.id)
            if busy || isLocked(summary.id) {
                skipped += 1
                continue
            }
            do {
                try env.store.writeTranscriptText(env.store.meta(summary.id))
                written += 1
            } catch {
                skipped += 1
            }
        }
        Self.log.notice("自分の名前を変えたので transcript.txt を書き直しました: \(written, privacy: .public) 件（飛ばした \(skipped, privacy: .public) 件）")
        return written
    }

    public nonisolated func avatar() -> Data? {
        env.store.avatar()
    }

    public nonisolated func saveAvatar(_ jpeg: Data) throws(MeetingStore.Failure) {
        try env.store.saveAvatar(jpeg)
    }

    public nonisolated func removeAvatar() throws(MeetingStore.Failure) {
        try env.store.removeAvatar()
    }

    public func shutdown() async {
        await stop(.appQuit)
        await finalizer.cancelAll()
        await chat.cancelAll()
    }

    public nonisolated func observeSleep() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.prepareForSleep()
        }
    }

    public nonisolated func prepareForSleep() {
        io.closeNow()
        Task { await self.stop(.sleep) }
    }

    /// 終了の信号を受けたときに、主スレッドも actor も通らずに録音のファイルを閉じ、終わりの時刻を残す
    @discardableResult
    public nonisolated func closeForTermination() -> String? {
        guard let id = io.closeNow() else { return nil }
        let endedAt = env.now()
        do {
            _ = try env.store.update(id) { meta in
                if meta.endedAt == nil { meta.endedAt = endedAt }
                meta.recordedUntil = endedAt
                if meta.finalize == .running { meta.finalize = .pending }
            }
        } catch {
            Self.log.error("終了の信号で録音の終わりを書けません: \(String(describing: type(of: error)), privacy: .public)")
        }
        recordingState.withLock { $0 = false }
        Self.log.notice("終了の信号を受けて録音のファイルを閉じました")
        return id
    }

    private func recognized(_ track: AudioTrack, _ update: RecognitionUpdate) {
        guard var recording = current else { return }
        let channel = track.channel(in: recording.meta.setup.scene)
        var cutter = recording.cutters[track] ?? PartialCutter()
        switch update {
        case let .partial(text):
            if let cut = cutter.partial(text, at: elapsed(recording)) {
                accept(track, Utterance(speaker: SpeakerLabel(channel: channel, number: nil), start: cut.start, end: cut.end, text: cut.text), in: &recording)
            }
            recording.continuation.yield(.partial(channel, cutter.shown))
        case let .final(text):
            recording.finalLags.append(elapsed(recording) - text.end)
            let rest = cutter.final(text.text)
            if PartialCutter.weight(rest.text) > 0 {
                let start = rest.start.map { min(max($0, text.start), text.end) } ?? text.start
                accept(track, Utterance(speaker: SpeakerLabel(channel: channel, number: nil), start: start, end: text.end, text: rest.text), in: &recording)
            } else {
                recording.continuation.yield(.partial(channel, ""))
            }
        }
        recording.cutters[track] = cutter
        current = recording
    }

    private func accept(_ track: AudioTrack, _ utterance: Utterance, in recording: inout Recording) {
        recording.health.finalized(track)
        if track == .remote {
            recording.echo.addRemote(utterance)
            publish(utterance, in: &recording)
        } else if recording.meta.setup.scene.capturesRemote {
            recording.echo.addMic(utterance, now: elapsed(recording))
        } else {
            publish(utterance, in: &recording)
        }
    }

    private func publish(_ utterance: Utterance, in recording: inout Recording) {
        recording.published.append(utterance)
        do {
            try env.store.appendLine(try TranscriptLog.line(utterance), to: recording.meta.id, .liveTranscript)
        } catch {
            if !recording.transcriptWriteReported {
                recording.transcriptWriteReported = true
                recording.continuation.yield(.problem(.transcriptWriteFailed))
            }
        }
        let corrected = recording.glossary.apply(utterance)
        recording.continuation.yield(.utterance(corrected))
        recording.translationFeed?.yield(corrected)
    }

    private func onTick() {
        guard var recording = current, !recording.stopping else { return }
        let now = env.now()
        for track in Array(recording.cutters.keys) {
            guard var cutter = recording.cutters[track], let cut = cutter.tick(at: elapsed(recording)) else { continue }
            recording.cutters[track] = cutter
            let channel = track.channel(in: recording.meta.setup.scene)
            accept(track, Utterance(speaker: SpeakerLabel(channel: channel, number: nil), start: cut.start, end: cut.end, text: cut.text), in: &recording)
            recording.continuation.yield(.partial(channel, cutter.shown))
        }
        let released = recording.echo.release(now: elapsed(recording))
        for u in released.kept { publish(u, in: &recording) }
        if recording.checkpoint.isDue(now: now) { checkpoint(now: now, in: &recording) }
        if recording.health.isDue(now: now) { checkHealth(now: now, in: &recording) }
        if recording.recorders[.remote] != nil, let cause = recording.remoteSilence.tick(now: now) {
            recording.continuation.yield(.remoteSilent(cause))
        }
        switch recording.watchdog.tick(now: now) {
        case .keep:
            current = recording
        case let .ask(reason):
            current = recording
            recording.continuation.yield(.askContinue(reason))
        case .stop:
            current = recording
            Task { await self.stop(.noAnswer) }
        }
    }

    private func checkHealth(now: Date, in recording: inout Recording) {
        let counters = recording.recorders.mapValues(\.counters)
        guard let health = recording.health.evaluate(now: now, counters: counters) else { return }
        Self.log.notice("録れているかの印が変わりました: \(String(describing: health.level), privacy: .public)・\(health.signature.joined(separator: " "), privacy: .public)")
        logCounters(counters, now: now, recording: recording)
        recording.continuation.yield(.health(health))
    }

    private func logCounters(_ counters: [AudioTrack: TrackCounters], now: Date, recording: Recording) {
        let elapsed = now.timeIntervalSince(recording.startedAt)
        for (track, c) in counters.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let filled = c.writtenSeconds > 0 ? c.filledSeconds / c.writtenSeconds : 0
            Self.log.info("経路 \(track.rawValue, privacy: .public): 経過 \(elapsed, format: .fixed(precision: 1), privacy: .public) 秒・届いた音 \(c.inputSeconds, format: .fixed(precision: 1), privacy: .public) 秒（\(c.inputFrames, privacy: .public) フレーム）・書いた \(c.writtenSeconds, format: .fixed(precision: 1), privacy: .public) 秒・無音で埋めた割合 \(filled, format: .fixed(precision: 2), privacy: .public)")
        }
    }

    private func checkpoint(now: Date, in recording: inout Recording) {
        logCounters(recording.recorders.mapValues(\.counters), now: now, recording: recording)
        do {
            _ = try env.store.update(recording.meta.id) { $0.recordedUntil = now }
        } catch {
            Self.log.error("録った時刻を書けません: \(String(describing: type(of: error)), privacy: .public)")
        }
        guard let free = env.freeBytes(env.store) else { return }
        if let level = recording.disk.check(freeBytes: free) {
            Self.log.warning("録音中のディスクの空きが少なくなりました: \(free, privacy: .public) バイト")
            recording.continuation.yield(.problem(.diskSpaceLow(level)))
        }
    }

    private func level(_ track: AudioTrack, _ dbfs: Float) {
        guard var recording = current else { return }
        let now = env.now()
        recording.health.heard(track, voiced: dbfs >= Self.voiceThresholdDBFS)
        if dbfs >= Self.voiceThresholdDBFS, recording.watchdog.heardVoice(at: now) {
            recording.continuation.yield(.askWithdrawn)
        }
        if track == .remote, dbfs >= AudioLevel.silenceThresholdDBFS { recording.remoteSilence.heardSound(at: now) }
        current = recording
        recording.continuation.yield(.level(track, dbfs))
    }

    func writeFailed(_ track: AudioTrack, _ count: Int) {
        guard var recording = current, !recording.writeReported.contains(track) else { return }
        recording.writeReported.insert(track)
        current = recording
        recording.continuation.yield(.problem(.writeFailed(track, count: count)))
    }

    private func dropped(_ count: Int) {
        current?.continuation.yield(.recognitionLagging(dropped: count))
    }

    private func problem(_ problem: MeetingProblem) {
        current?.continuation.yield(.problem(problem))
    }

    func sourceEvent(_ track: AudioTrack, _ event: AudioSourceEvent) async {
        if case let .microphone(status) = event, track == .mic {
            microphone = status
            current?.continuation.yield(.microphone(status))
            return
        }
        guard current != nil else { return }
        switch event {
        case .rebuilt, .reopenedSameDevice, .lost, .failed: current?.health.deviceChanged(track, at: env.now())
        case .microphone, .silent, .resumed: break
        }
        switch (track, event) {
        case (.mic, .rebuilt):
            problem(.inputRebuilt)
        case (.mic, .reopenedSameDevice):
            return
        case (.mic, .lost):
            problem(.inputLost)
        case (.mic, .failed):
            Self.log.error("マイクを開き直せないので録音を止めます")
            await stop(.failure)
        case (.mic, .silent):
            current?.continuation.yield(.microphoneSilent)
        case (.mic, .resumed):
            current?.continuation.yield(.microphoneResumed)
        case (.remote, .rebuilt):
            current?.remoteSilence.deviceChanged()
            problem(.remoteRebuilt)
        case (.remote, .reopenedSameDevice):
            current?.remoteSilence.deviceChanged()
        case (.remote, .lost):
            current?.remoteSilence.deviceChanged()
            problem(.remoteLost)
        case (.remote, .failed):
            current?.remoteSilence.deviceChanged()
            problem(.remoteUnavailable)
        case (_, .microphone), (.remote, .silent), (.remote, .resumed):
            return
        }
    }

    private func elapsed(_ recording: Recording) -> Double {
        env.now().timeIntervalSince(recording.startedAt)
    }

    private func reporter(_ track: AudioTrack) -> ChannelRecorder.Reporter {
        ChannelRecorder.Reporter(
            level: { [weak self] db in
                guard let self else { return }
                Task { await self.level(track, db) }
            },
            writeFailed: { [weak self] count in
                guard let self else { return }
                Task { await self.writeFailed(track, count) }
            },
            dropped: { [weak self] count in
                guard let self else { return }
                Task { await self.dropped(count) }
            }
        )
    }

    private func startTranslation(meta: MeetingMeta, continuation: AsyncStream<MeetingEvent>.Continuation, in recording: inout Recording) async {
        let language = meta.setup.language
        let readiness = await env.translator.readiness(language)
        guard readiness == .installed else {
            Self.log.info("訳の言語のデータが入っていないので訳しません")
            return
        }
        let (feed, feeder) = AsyncStream.makeStream(of: Utterance.self)
        let translator = env.translator
        let store = env.store
        let id = meta.id
        recording.translationFeed = feeder
        recording.translationPump = Task {
            var reported = false
            for await utterance in feed where !utterance.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    guard let line = TranslationLog.pair([utterance], try await translator.translate([utterance.text], language)).first else { continue }
                    continuation.yield(.translation(line))
                    try store.appendLine(TranslationLog.line(line), to: id, .liveTranslation)
                } catch {
                    if Task.isCancelled { return }
                    Self.log.error("発言を訳せません: \(String(describing: error), privacy: .public)")
                    if !reported {
                        reported = true
                        continuation.yield(.problem(.translationFailed))
                    }
                }
            }
        }
    }

    private func abandon(_ id: String, recorders: [ChannelRecorder]) async {
        for recorder in recorders { recorder.close() }
        do {
            try env.store.delete(id)
        } catch {
            Self.log.error("始められなかった会議のフォルダを消せません")
        }
        recordingState.withLock { $0 = false }
        await finalizer.setRecording(false)
    }

    private nonisolated func glossaryReplace(_ id: String) -> GlossaryReplace {
        do {
            return env.store.glossaryReplace(for: try env.store.meta(id).setup.tags)
        } catch {
            Self.log.error("会議の記録を読めないので、用語の辞書を当てません")
            return GlossaryReplace([])
        }
    }

    public nonisolated func glossary() throws(MeetingStore.Failure) -> Glossary {
        try env.store.glossary()
    }

    public func updateGlossary(_ change: @Sendable (Glossary) -> Glossary) async throws(MeetingStore.Failure) -> Glossary {
        let next = change(try env.store.glossary())
        try env.store.saveGlossary(next)
        return next
    }

    /// 最後に探した誤りの候補。辞書に入った語と「今後出さない」にした語は外す（Claude は呼ばない）
    public nonisolated func glossaryCandidates(_ id: String) -> GlossaryCandidateSet? {
        guard var found = env.store.glossaryCandidates(id) else { return nil }
        let tags = (try? env.store.meta(id).setup.tags) ?? []
        found.items = GlossaryCandidates.filtered(found.items, known: env.store.glossaryEntries(for: tags), ignored: Set(env.store.glossaryIgnored()))
        return found
    }

    /// 誤りの候補を Claude（Haiku）で探す。確定版の文字起こしがある会議だけ
    public func findGlossaryCandidates(_ id: String) async throws(ChatFailure) -> GlossaryCandidateSet {
        guard env.store.exists(id, .meta), !deleting.contains(id) else { throw .notFound }
        guard current?.meta.id != id, stoppingID != id else { throw .stopping }
        guard await !finalizer.isBusy(id) else { throw .finalizing }
        guard !isLocked(id) else { throw .stopping }
        return try await chat.findGlossaryCandidates(id, ignored: Set(env.store.glossaryIgnored()))
    }

    /// 選んだ候補を辞書に入れ、その会議の `transcript.txt` と画面に当て直す
    public func importGlossaryCandidates(_ id: String, _ picks: [GlossaryPick], scope: GlossaryScope) async throws(MeetingStore.Failure) -> GlossaryImport {
        guard env.store.exists(id, .meta), !deleting.contains(id) else { throw .notFound }
        let previous = try env.store.glossary()
        let glossary = try await updateGlossary { GlossaryCandidates.importing(picks, into: $0, scope: scope) }
        await rewriteTranscriptText(id)
        return GlossaryImport(glossary: glossary, detail: detail(id), previous: previous)
    }

    /// 取り込みを元に戻し、その会議の `transcript.txt` と画面に当て直す
    public func revertGlossaryImport(_ id: String, _ picks: [GlossaryPick], scope: GlossaryScope, previous: Glossary) async throws(MeetingStore.Failure) -> GlossaryImport {
        guard env.store.exists(id, .meta), !deleting.contains(id) else { throw .notFound }
        let glossary = try await updateGlossary { GlossaryCandidates.reverting(picks, in: $0, scope: scope, before: previous) }
        await rewriteTranscriptText(id)
        return GlossaryImport(glossary: glossary, detail: detail(id))
    }

    private func rewriteTranscriptText(_ id: String) async {
        guard !isLocked(id), current?.meta.id != id, await !finalizer.isBusy(id) else { return }
        do {
            try env.store.writeTranscriptText(try env.store.meta(id))
        } catch {
            Self.log.error("辞書を当て直した transcript.txt を書けません")
        }
    }

    public nonisolated func ignoreGlossaryCandidate(_ wrong: String) throws(MeetingStore.Failure) {
        try env.store.addGlossaryIgnored(wrong)
    }

    public func setTitle(_ id: String, _ title: String?) throws(MeetingStore.Failure) -> MeetingMeta {
        guard env.store.exists(id, .meta), !deleting.contains(id) else { throw .notFound }
        return try env.store.update(id) { $0.title = MeetingTitle.normalize(title) }
    }

}

final class LiveIO: Sendable {
    private struct Parts: Sendable {
        var meetingID: String?
        var sources: [any AudioSource] = []
        var recorders: [ChannelRecorder] = []
    }

    private let parts = Mutex(Parts())

    func set(meetingID: String, sources: [any AudioSource], recorders: [ChannelRecorder]) {
        parts.withLock { $0 = Parts(meetingID: meetingID, sources: sources, recorders: recorders) }
    }

    func clear() {
        parts.withLock { $0 = Parts() }
    }

    /// 閉じた録音の会議の id（録音していなければ nil）
    @discardableResult
    func closeNow() -> String? {
        let taken = parts.withLock { p -> Parts in
            defer { p = Parts() }
            return p
        }
        for source in taken.sources { source.stop() }
        for recorder in taken.recorders { recorder.close() }
        return taken.meetingID
    }
}

extension MeetingStore {
    static func removeQuietly(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            AppLog.logger("MeetingStore").warning("一時フォルダを消せません")
        }
    }
}
