import AppLogging
import Foundation
import MeetingDomain

/// Claude を起こすのに要るもの（Ask の段）
public struct ClaudeContext: Sendable {
    public var resolveClaude: @Sendable () -> (path: String, environment: [String: String])?
    public var homeDirectory: String
    public var process: AdvisorProcess
    public var now: @Sendable () -> Date
    public var makeID: @Sendable () -> UUID
    public var timeout: Duration?
    public var timeZone: TimeZone
    public var meetingBudgetUSD: Double

    /// 1 会議で Claude に使う費用の上限（ドル）
    public static let defaultMeetingBudgetUSD = 200.0

    public init(
        resolveClaude: @escaping @Sendable () -> (path: String, environment: [String: String])?,
        homeDirectory: String,
        process: @escaping AdvisorProcess,
        now: @escaping @Sendable () -> Date = Date.init,
        makeID: @escaping @Sendable () -> UUID = UUID.init,
        timeout: Duration? = nil,
        timeZone: TimeZone = .current,
        meetingBudgetUSD: Double = ClaudeContext.defaultMeetingBudgetUSD
    ) {
        self.resolveClaude = resolveClaude
        self.homeDirectory = homeDirectory
        self.process = process
        self.now = now
        self.makeID = makeID
        self.timeout = timeout
        self.timeZone = timeZone
        self.meetingBudgetUSD = meetingBudgetUSD
    }
}

public actor MeetingChatEngine {
    private static let log = AppLog.logger("MeetingChat")

    private let store: MeetingStore
    private let context: ClaudeContext
    private var running: Set<String> = []
    private var stages: [String: Task<AdvisorOutcome, any Error>] = [:]
    private var held: Set<String> = []
    private var closed = false
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    public static let cancelTimeout: Duration = .seconds(5)

    public init(store: MeetingStore, context: ClaudeContext) {
        self.store = store
        self.context = context
    }

    public func isRunning(_ scope: String) -> Bool { running.contains(scope) }

    func hasStage(_ scope: String) -> Bool { stages[scope] != nil }

    public func cancelAll(timeout: Duration = cancelTimeout) async {
        closed = true
        for task in stages.values { task.cancel() }
        guard !running.isEmpty else { return }
        let stopped = await Deadline.wait(timeout) { await self.waitUntilIdle() }
        if !stopped { Self.log.warning("質問が止まるのを待ちきれませんでした") }
    }

    func waitUntilIdle() async {
        guard !running.isEmpty else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    public func hold(_ scope: String) -> Bool {
        guard !running.contains(scope), !held.contains(scope) else { return false }
        held.insert(scope)
        return true
    }

    public func release(_ scope: String) {
        held.remove(scope)
    }

    private func finish(_ scope: String) {
        running.remove(scope)
        guard running.isEmpty else { return }
        let waiters = idleWaiters
        idleWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    public func history(_ scope: String) -> [ChatTurn] {
        do {
            guard let url = try historyURL(scope, creating: false), FileManager.default.fileExists(atPath: url.path) else { return [] }
            let (turns, dropped) = ChatLog.parse(String(decoding: try Data(contentsOf: url), as: UTF8.self))
            if dropped > 0 { Self.log.warning("質問の履歴から読めない行を \(dropped, privacy: .public) 件飛ばしました") }
            return turns
        } catch {
            Self.log.error("質問の履歴を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return []
        }
    }

    public func clear(_ scope: String) throws(ChatFailure) {
        guard !running.contains(scope) else { throw .running }
        do {
            guard let url = try historyURL(scope, creating: false), FileManager.default.fileExists(atPath: url.path) else { return }
            try FileManager.default.removeItem(at: url)
        } catch {
            Self.log.error("質問の履歴を消せません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func ask(_ id: String, question: String) async throws(ChatFailure) -> ChatTurn {
        try await perform(id, question: question) { question, history throws(ChatFailure) in
            try await self.askMeeting(id, question: question, history: history)
        }
    }

    public func askLive(
        _ id: String, question: String, material: LiveChatMaterial, onCost: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws(ChatFailure) -> ChatTurn {
        try await perform(id, question: question) { question, history throws(ChatFailure) in
            try await self.askDuringRecording(id, question: question, material: material, history: history, onCost: onCost)
        }
    }

    private func perform(
        _ scope: String, question: String, answer: (String, [ChatTurn]) async throws(ChatFailure) -> ChatTurn
    ) async throws(ChatFailure) -> ChatTurn {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw .emptyQuestion }
        guard !closed else { throw .interrupted }
        guard !held.contains(scope) else { throw .notFound }
        guard running.insert(scope).inserted else { throw .running }
        defer { finish(scope) }
        let turn = try await answer(question, ChatHistory.recent(self.history(scope)))
        do {
            guard let url = try historyURL(scope, creating: true) else { throw ChatFailure.write }
            try append(try ChatLog.line(turn), to: url)
        } catch {
            Self.log.error("質問の履歴を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
        return turn
    }

    private func askMeeting(_ id: String, question: String, history: [ChatTurn]) async throws(ChatFailure) -> ChatTurn {
        let meta: MeetingMeta
        do {
            meta = try store.meta(id)
        } catch {
            throw .notFound
        }
        if meta.costUSD >= context.meetingBudgetUSD {
            Self.log.error("1 会議の費用の上限に達しているので質問に答えません")
            throw .meetingBudget
        }
        let source = store.currentSource(id)
        let glossary = store.glossaryEntries(for: meta.setup.tags)
        let lines: [NumberedLine]
        do {
            lines = LineNumbering.numbered(GlossaryReplace(glossary).apply(try store.transcript(id, source: source)))
        } catch {
            Self.log.error("書き起こしを読めません")
            throw .emptyTranscript
        }
        guard !lines.isEmpty else { throw .emptyTranscript }
        let prompt = ChatPrompt.meeting(
            question: question,
            transcript: LineNumbering.render(lines, naming: source.naming, names: meta.speakerNames),
            history: history, startedAt: meta.startedAt, endedAt: meta.endedAt, tags: meta.setup.tags,
            glossary: glossary.map(\.term), language: meta.setup.language, timeZone: context.timeZone,
            selfName: meta.speakerNames.selfDisplayName
        )
        let run = try await run(prompt, stage: .chat, scope: id, costTo: id)
        let reply: (answer: String, refs: [ChatRef])
        do {
            reply = try ChatReply.meeting(run.text, lineCount: lines.count)
        } catch {
            throw .stage(.unreadableReply)
        }
        let basis = ChatBasis(source: source)
        let refs = reply.refs.map { $0.anchored(lines: lines, basis: basis) }
        return ChatTurn(id: context.makeID(), askedAt: context.now(), question: question, answer: reply.answer, refs: refs, costUSD: run.costUSD)
    }

    private func askDuringRecording(
        _ id: String, question: String, material: LiveChatMaterial, history: [ChatTurn], onCost: @escaping @Sendable (Double) async -> Void
    ) async throws(ChatFailure) -> ChatTurn {
        let billed: Double
        do {
            billed = try store.meta(id).costUSD
        } catch {
            throw .notFound
        }
        if billed >= context.meetingBudgetUSD {
            Self.log.error("1 会議の費用の上限に達しているので会議中の質問に答えません")
            throw .meetingBudget
        }
        let lines = material.lines
        guard !lines.isEmpty else { throw .emptyTranscript }
        var material = material
        material.meta.speakerNames.selfName = store.preferences().selfName
        let prompt = ChatPrompt.live(question: question, material: material, history: history, timeZone: context.timeZone)
        let run = try await run(prompt, stage: .liveChat, scope: id, costTo: id, onCost: onCost)
        let reply: (answer: String, refs: [ChatRef])
        do {
            reply = try ChatReply.meeting(run.text, lineCount: lines.count)
        } catch {
            throw .stage(.unreadableReply)
        }
        let refs = reply.refs.map { $0.anchored(lines: lines, basis: .liveArrival) }
        return ChatTurn(id: context.makeID(), askedAt: context.now(), question: question, answer: reply.answer, refs: refs, costUSD: run.costUSD)
    }

    /// 誤りの候補を探す（押したときだけ。Haiku で 1 回）。結果は会議のフォルダに残し、開き直しても呼ばない
    public func findGlossaryCandidates(_ id: String, ignored: Set<String>) async throws(ChatFailure) -> GlossaryCandidateSet {
        guard !closed else { throw .interrupted }
        guard !held.contains(id) else { throw .notFound }
        let scope = "glossary:" + id
        guard running.insert(scope).inserted else { throw .running }
        defer { finish(scope) }
        let meta: MeetingMeta
        do {
            meta = try store.meta(id)
        } catch {
            throw .notFound
        }
        if meta.costUSD >= context.meetingBudgetUSD {
            Self.log.error("1 会議の費用の上限に達しているので誤りの候補を探しません")
            throw .meetingBudget
        }
        guard store.exists(id, .transcript) else { throw .emptyTranscript }
        let glossary = store.glossaryEntries(for: meta.setup.tags)
        let lines: [NumberedLine]
        do {
            lines = LineNumbering.numbered(GlossaryReplace(glossary).apply(try store.transcript(id, source: .final)))
        } catch {
            Self.log.error("書き起こしを読めません")
            throw .emptyTranscript
        }
        guard !lines.isEmpty else { throw .emptyTranscript }
        let prompt = GlossaryCandidates.prompt(
            transcript: LineNumbering.render(lines, naming: .final, names: meta.speakerNames),
            tags: meta.setup.tags,
            speakers: Set(meta.speakerNames.names.keys.map { meta.speakerNames.name(for: $0, .final) } + [meta.speakerNames.selfDisplayName]).sorted(),
            known: glossary.map(\.term)
        )
        let run = try await run(prompt, stage: .glossaryCandidates, scope: scope, costTo: id)
        let items: [GlossaryCandidate]
        do {
            items = try GlossaryCandidates.parse(run.text, lines: lines, known: glossary, ignored: ignored)
        } catch {
            throw .stage(.unreadableReply)
        }
        let result = GlossaryCandidateSet(createdAt: context.now(), items: items, costUSD: run.costUSD)
        do {
            try store.write(try GlossaryCandidates.encode(result), to: id, .glossaryCandidates)
        } catch {
            Self.log.error("誤りの候補を残せません")
        }
        return result
    }

    private func run(
        _ prompt: String, stage: AdvisorStage, scope: String, costTo id: String?,
        onCost: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws(ChatFailure) -> AdvisorRun {
        guard !closed else { throw .interrupted }
        guard let claude = context.resolveClaude() else { throw .claudeNotFound }
        let directory = FileManager.default.temporaryDirectory.appending(path: EngineNames.temporaryDirectory("chat"), directoryHint: .isDirectory)
        defer { MeetingStore.removeQuietly(directory) }
        let launch: AdvisorLaunch
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            launch = AdvisorLaunch.make(
                stage: stage, claudePath: claude.path, homeDirectory: context.homeDirectory,
                emptyDirectory: directory, environment: claude.environment
            )
        } catch {
            Self.log.error("質問の段を起動できません")
            throw .stage(.launch)
        }
        let outcome: AdvisorOutcome
        do {
            let context = self.context
            let task = Task { try await AdvisorRunner.run(stage: stage, launch: launch, prompt: prompt, process: context.process, timeout: context.timeout, now: context.now) }
            stages[scope] = task
            defer { stages[scope] = nil }
            outcome = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            await charge(id, stage.spec.maxBudgetUSD, onCost)
            Self.log.info("質問を止めました")
            throw .interrupted
        }
        switch outcome {
        case let .failure(failure, cost):
            await charge(id, cost, onCost)
            Self.log.error("質問の段が失敗しました（費用 \(cost, privacy: .public) ドル）")
            throw .stage(failure)
        case let .success(run):
            await charge(id, run.costUSD, onCost)
            Self.log.info("質問の段が済みました（費用 \(run.costUSD, privacy: .public) ドル）")
            return run
        }
    }

    private func charge(_ id: String?, _ usd: Double, _ onCost: @Sendable (Double) async -> Void) async {
        guard let id else { return }
        if usd.isFinite, usd > 0 { await onCost(usd) }
        do {
            _ = try store.update(id) { $0.addCost(usd) }
        } catch {
            Self.log.error("質問の費用を書けません")
        }
    }

    private func historyURL(_ id: String, creating: Bool) throws -> URL? {
        try store.url(id, .chat)
    }

    private func append(_ line: String, to url: URL) throws {
        let data = Data((line + "\n").utf8)
        guard FileManager.default.fileExists(atPath: url.path) else {
            try data.write(to: url)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer {
            do { try handle.close() } catch { Self.log.warning("ファイルを閉じられません") }
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }
}
