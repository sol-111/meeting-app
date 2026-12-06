import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

@Suite struct LiveChatCoordinatorTests {
    static let base: UInt64 = 1_000_000_000

    let temp: TempRoot
    let store: MeetingStore
    let clock = TestClock(Date(timeIntervalSince1970: 1_794_456_306))

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    static func liveClaude(cost: Double = 0.3) -> FakeClaude {
        FakeClaude { _, prompt in
            guard prompt.contains("相談役") else { return [] }
            return [FakeClaude.initLine(tools: []), FakeClaude.result(#"{"answer":"水曜までに回答します","refs":[1,9]}"#, cost: cost)]
        }
    }

    static func onlyLive(_ gated: GatedClaude) -> AdvisorProcess {
        { launch, prompt in
            prompt.contains("相談役") ? gated.process(launch, prompt) : AsyncThrowingStream { $0.finish() }
        }
    }

    func coordinator(_ process: @escaping AdvisorProcess) -> MeetingCoordinator {
        let clock = self.clock
        let mic = self.mic
        return MeetingCoordinator(environment: MeetingCoordinator.Environment(
            store: store,
            now: { clock.now },
            hostNow: { Self.base },
            makeSource: { _, _ in mic },
            recognize: scriptedRecognizer,
            tick: { try await Task.sleep(for: .milliseconds(5)) },
            resolveClaude: { ("/bin/claude", ["PATH": "/bin"]) },
            homeDirectory: "/h",
            advisorProcess: process,
            finalizeSteps: FakeFinalizeSteps()
        ))
    }

    let mic = PushSource()

    func record(_ c: MeetingCoordinator, utter: Bool = true) async throws -> (id: String, events: Collected<MeetingEvent>, watcher: Task<Void, Never>) {
        let stream = try await c.start(MeetingSetup(scene: .inPerson, tags: ["acme"]))
        let events = Collected<MeetingEvent>()
        let watcher = Task { for await e in stream { events.append(e) } }
        if utter { await speak(events) }
        let id = try #require(store.list().first?.id)
        return (id, events, watcher)
    }

    func speak(_ events: Collected<MeetingEvent>) async {
        mic.push(at: 1, amplitude: 0.3, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
    }

    @Test func 録音中の質問は会議中の段で答え根拠と費用と履歴を残し会議の後も続けて見える() async throws {
        let fake = Self.liveClaude()
        let c = coordinator(fake.process)
        let (id, _, watcher) = try await record(c)

        let turn = try await c.ask(id, question: "いつ回答する？")
        #expect(turn.answer == "水曜までに回答します")
        #expect(turn.refs.map(\.line) == [1])
        #expect(turn.refs.first?.basis == .liveArrival)
        #expect(turn.refs.first?.start.map { abs($0 - 1) < 0.2 } == true)
        #expect(turn.costUSD == 0.3)
        #expect(try store.meta(id).costUSD == 0.3)

        let call = try #require(fake.recorded.first)
        #expect(FakeClaude.stage(of: call.launch).map { $0.spec.model } == .opus)
        let budget = try #require(call.launch.arguments.firstIndex(of: "--max-budget-usd"))
        #expect(call.launch.arguments[budget + 1] == String(AdvisorStage.liveChat.spec.maxBudgetUSD))
        #expect(call.prompt.contains("[#1 00:00:0"))
        #expect(call.prompt.contains(": 来週の水曜日までに回答します\n</transcript>"))
        #expect(call.prompt.contains("<draft>") == false)

        await c.stop(.user)
        await watcher.value
        await c.finalizer.waitUntilIdle()
        #expect(await c.chatHistory(id) == [turn])
        #expect(abs(try store.meta(id).costUSD - 0.3) < 0.0001)
        await c.shutdown()
    }

    @Test func 録音中の質問には録音を始めたときの辞書の表記を渡す() async throws {
        let fake = Self.liveClaude()
        let c = coordinator(fake.process)
        _ = try await c.updateGlossary { $0.upserting(GlossaryEntry(term: "Bakupu"), in: .global) }
        let (id, _, watcher) = try await record(c)
        _ = try await c.updateGlossary { $0.upserting(GlossaryEntry(term: "Zippo"), in: .global) }

        _ = try await c.ask(id, question: "q")
        let prompt = try #require(fake.recorded.first?.prompt)
        #expect(prompt.contains("Bakupu"))
        #expect(prompt.contains("Zippo") == false)

        await c.stop(.user)
        await watcher.value
        await c.shutdown()
    }

    @Test func 録音中の質問は発言が無い費用の上限に達した走っている間は断る() async throws {
        let gated = GatedClaude(reply: #"{"answer":"a","refs":[1]}"#, cost: 0.5)
        let c = coordinator(Self.onlyLive(gated))
        let (id, events, watcher) = try await record(c, utter: false)
        await #expect(throws: ChatFailure.emptyTranscript) { try await c.ask(id, question: "q") }

        await speak(events)
        _ = try store.update(id) { $0.addCost(ClaudeContext.defaultMeetingBudgetUSD) }
        await #expect(throws: ChatFailure.meetingBudget) { try await c.ask(id, question: "q") }
        _ = try store.update(id) { $0.costUSD = 0 }

        let asking = Task { try await c.ask(id, question: "q") }
        #expect(await eventually { gated.calls.values.count == 1 })
        await #expect(throws: ChatFailure.running) { try await c.ask(id, question: "q2") }
        gated.release()
        _ = try await asking.value
        await c.stop(.user)
        await watcher.value
        await c.shutdown()
    }

    @Test func 答えを待つ間に録音を止めても段は続け答えと費用を残す() async throws {
        let gated = GatedClaude(reply: #"{"answer":"水曜です","refs":[1]}"#, cost: 0.5)
        let c = coordinator(Self.onlyLive(gated))
        let (id, _, watcher) = try await record(c)

        let asking = Task { try await c.ask(id, question: "q") }
        #expect(await eventually { gated.calls.values.count == 1 })
        await c.stop(.user)
        await watcher.value
        await #expect(throws: MeetingStore.Failure.busy) { try await c.delete(id) }

        gated.release()
        let turn = try await asking.value
        #expect(turn.answer == "水曜です")
        #expect(turn.refs.first?.basis == .liveArrival)
        await c.finalizer.waitUntilIdle()
        #expect(await c.chatHistory(id).map(\.id) == [turn.id])
        #expect(abs(try store.meta(id).costUSD - 0.5) < 0.0001)
        await c.shutdown()
    }

    @Test func 会議中の質問は記録の費用が上限に達していれば断り下なら費用を知らせる() async throws {
        let fake = Self.liveClaude()
        var meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        let chat = MeetingChatEngine(store: store, context: ClaudeContext(resolveClaude: { ("/bin/claude", [:]) }, homeDirectory: "/h", process: fake.process))
        let material = LiveChatMaterial(meta: meta, utterances: [Utterance(speaker: .me, start: 1, end: 2, text: "始めます")])
        meta.costUSD = ClaudeContext.defaultMeetingBudgetUSD
        try store.save(meta)
        await #expect(throws: ChatFailure.meetingBudget) { try await chat.askLive(meta.id, question: "q", material: material) }
        #expect(fake.recorded.isEmpty)

        meta.costUSD = 1
        try store.save(meta)
        let noted = Collected<Double>()
        _ = try await chat.askLive(meta.id, question: "q", material: material) { noted.append($0) }
        #expect(noted.values == [0.3])
    }
}
