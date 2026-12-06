import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain

@Suite struct MeetingChatEngineTests {
    let temp: TempRoot
    let store: MeetingStore
    let clock = TestClock(Date(timeIntervalSince1970: 1_794_456_306))

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    /// 質問の段に `reply` を返す偽の claude
    static func claude(cost: Double = 0.4, _ reply: @escaping @Sendable (String) -> String) -> FakeClaude {
        FakeClaude { _, prompt in
            guard prompt.contains("案内役") else { return [] }
            return [FakeClaude.initLine(tools: []), FakeClaude.result(reply(prompt), cost: cost)]
        }
    }

    func coordinator(_ process: AdvisorProcess?, chatTimeout: Duration? = nil) -> MeetingCoordinator {
        let clock = self.clock
        let found: (path: String, environment: [String: String])? = process == nil ? nil : ("/bin/claude", ["PATH": "/bin"])
        let silent: AdvisorProcess = { _, _ in AsyncThrowingStream { $0.finish() } }
        return MeetingCoordinator(environment: MeetingCoordinator.Environment(
            store: store,
            now: { clock.now },
            makeSource: { _, _ in PushSource() },
            recognize: scriptedRecognizer,
            resolveClaude: { found },
            homeDirectory: "/h",
            advisorProcess: process ?? silent,
            finalizeSteps: FakeFinalizeSteps(),
            chatTimeout: chatTimeout
        ))
    }

    /// ② が済んだ会議（確定版の発言 2 つ）
    @discardableResult
    func meeting(daysAgo: Double = 1, tags: [String] = ["acme"], texts: [String] = ["始めます", "見積もりを来週出します"], cost: Double = 0) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: .web, tags: tags), at: clock.now.addingTimeInterval(-daysAgo * 86_400))
        meta.endedAt = meta.startedAt.addingTimeInterval(600)
        meta.finalize = .done
        meta.costUSD = cost
        try store.save(meta)
        let utterances = texts.enumerated().map { Utterance(speaker: .me, start: Double($0.offset * 60), end: Double($0.offset * 60 + 5), text: $0.element) }
        try store.write(Data(try utterances.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        return meta
    }

    @Test func 会議1件に番号つきの全文と前のやりとりだけを渡し答えと費用と履歴を残す() async throws {
        let fake = Self.claude { _ in #"{"answer":"来週です","refs":[2,9]}"# }
        let c = coordinator(fake.process)
        let meta = try meeting()
        // 前の版の議事録が残っていても渡さない
        try store.write(Data(#"{"title":"定例","decisions":[{"text":"議事録の決定"}]}"#.utf8), to: meta.id, .minutes)

        let first = try await c.ask(meta.id, question: " いつ出す？ ")
        #expect(first.question == "いつ出す？")
        #expect(first.answer == "来週です")
        #expect(first.refs.map(\.line) == [2])
        // 番号の振り方が変わっても行を探し直せるように、行の時刻と振り方を残す
        #expect(first.refs.first?.start == 60)
        #expect(first.refs.first?.basis?.source == .final)
        #expect(first.costUSD == 0.4)
        let call = try #require(fake.recorded.first)
        #expect(call.launch.arguments.contains("10.0") && call.launch.arguments.contains("opus"))
        #expect(call.prompt.contains("[#2 00:01:00] 自分: 見積もりを来週出します"))
        #expect(call.prompt.contains("議事録の決定") == false)
        #expect(call.prompt.contains("<minutes>") == false)
        #expect(call.prompt.contains("<history>\n（なし）"))

        _ = try await c.ask(meta.id, question: "誰が？")
        #expect(fake.recorded.last?.prompt.contains("問い: いつ出す？\n答え: 来週です") == true)
        #expect(await c.chatHistory(meta.id).map(\.question) == ["いつ出す？", "誰が？"])
        #expect(try store.meta(meta.id).costUSD == 0.8)
        #expect(store.exists(meta.id, .chat))

        try await c.clearChat(meta.id)
        #expect(await c.chatHistory(meta.id).isEmpty)
        // 無い履歴を消しても失敗にしない
        try await c.clearChat(meta.id)
    }

    @Test func 読めない答えは失敗にして費用を足す() async throws {
        let fake = Self.claude { _ in "答えられません" }
        let c = coordinator(fake.process)
        let meta = try meeting()
        await #expect(throws: ChatFailure.stage(.unreadableReply)) {
            try await c.ask(meta.id, question: "q")
        }
        #expect(try store.meta(meta.id).costUSD == 0.4)
        #expect(await c.chatHistory(meta.id).isEmpty)
    }

    @Test func 断る理由() async throws {
        let fake = Self.claude { _ in #"{"answer":"a","refs":[]}"# }
        let c = coordinator(fake.process)
        let spent = try meeting(cost: ClaudeContext.defaultMeetingBudgetUSD)
        let empty = try meeting(texts: [])
        await #expect(throws: ChatFailure.emptyQuestion) { try await c.ask(spent.id, question: " \n") }
        await #expect(throws: ChatFailure.meetingBudget) { try await c.ask(spent.id, question: "q") }
        await #expect(throws: ChatFailure.emptyTranscript) { try await c.ask(empty.id, question: "q") }
        await #expect(throws: ChatFailure.notFound) { try await c.ask("2000-01-01_000000", question: "q") }
        await #expect(throws: ChatFailure.notFound) { try await c.ask("../x", question: "q") }
        #expect(fake.recorded.isEmpty)

        let other = try meeting(daysAgo: 3)
        let missing = coordinator(nil)
        await #expect(throws: ChatFailure.claudeNotFound) { try await missing.ask(other.id, question: "q") }
    }

    @Test func 段の失敗と時間切れは理由を返し止めたら上限額を足す() async throws {
        let failing = FakeClaude { _, prompt in
            guard prompt.contains("案内役") else { return [] }
            return [FakeClaude.initLine(tools: []), FakeClaude.result("", cost: 0.1, error: true, subtype: "error_max_budget_usd")]
        }
        let meta = try meeting()
        await #expect(throws: ChatFailure.stage(.budget)) {
            try await coordinator(failing.process).ask(meta.id, question: "q")
        }
        #expect(try store.meta(meta.id).costUSD == 0.1)

        let slow = coordinator(FakeClaude.hanging(), chatTimeout: .milliseconds(50))
        await #expect(throws: ChatFailure.stage(.timeout)) { try await slow.ask(meta.id, question: "q") }
        #expect(try store.meta(meta.id).costUSD == 0.1 + AdvisorStage.chat.spec.maxBudgetUSD)

        let hanging = coordinator(FakeClaude.hanging())
        let id = meta.id
        let task = Task { try await hanging.ask(id, question: "q") }
        #expect(await eventually { await hanging.chat.isRunning(id) })
        // 走っている間は同じ会議へ聞けず、履歴も消せず、会議も消せない
        await #expect(throws: ChatFailure.running) { try await hanging.ask(id, question: "q2") }
        await #expect(throws: ChatFailure.running) { try await hanging.clearChat(id) }
        await #expect(throws: MeetingStore.Failure.busy) { try await hanging.delete(id) }
        task.cancel()
        await #expect(throws: ChatFailure.interrupted) { try await task.value }
        #expect(try store.meta(meta.id).costUSD == 0.1 + AdvisorStage.chat.spec.maxBudgetUSD + AdvisorStage.chat.spec.maxBudgetUSD)

        // アプリの終了でも止める
        let quitting = coordinator(FakeClaude.hanging())
        let asking = Task { try await quitting.ask(id, question: "q") }
        #expect(await eventually { await quitting.chat.hasStage(id) })
        await quitting.shutdown()
        await #expect(throws: ChatFailure.interrupted) { try await asking.value }
    }

    @Test func 検索は辞書で直した題と文字起こしから探し変わったら読み直す() async throws {
        let c = coordinator(nil)
        try store.saveGlossary(Glossary(global: [GlossaryEntry(term: "Bakupu", variants: ["ばくぷ"])]))
        let a = try meeting(daysAgo: 1, texts: ["ばくぷ の件", "見積もり"])
        let b = try meeting(daysAgo: 3, tags: ["採用"], texts: ["面接"])
        // 前の版の議事録の中身では当たらない
        try store.write(Data(#"{"title":"定例","decisions":[{"text":"議事録だけの語"}]}"#.utf8), to: a.id, .minutes)
        #expect(await c.search(MeetingSearchQuery()).isEmpty)
        let hits = await c.search(MeetingSearchQuery(text: "ばくぷ"))
        #expect(hits.map(\.meetingID) == [a.id])
        #expect(hits.first?.snippets.first == SearchSnippet(text: "Bakupu の件", line: 1))
        #expect(await c.search(MeetingSearchQuery(text: "議事録だけの語")).isEmpty)
        #expect(await c.search(MeetingSearchQuery(tag: "採用")).map(\.meetingID) == [b.id])

        clock.advance(1)
        let changed = [Utterance(speaker: .me, start: 0, end: 1, text: "書類選考")]
        try store.write(Data(try changed.map(TranscriptLog.line).joined(separator: "\n").utf8), to: b.id, .transcript)
        #expect(await c.search(MeetingSearchQuery(text: "書類")).map(\.meetingID) == [b.id])
        try store.delete(b.id)
        #expect(await c.search(MeetingSearchQuery(text: "書類")).isEmpty)
    }
}
