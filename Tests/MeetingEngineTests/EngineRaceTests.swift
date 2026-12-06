import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain

/// 返事を開けるまで待たせる偽の claude（質問の段）。開けたら `reply` を返す
final class GatedClaude: Sendable {
    private let open = Mutex(false)
    let calls = Collected<String>()
    let reply: String
    let cost: Double

    init(reply: String, cost: Double = 0.5) {
        self.reply = reply
        self.cost = cost
    }

    func release() { open.withLock { $0 = true } }
    private var isOpen: Bool { open.withLock { $0 } }

    var process: AdvisorProcess {
        { _, prompt in
            self.calls.append(prompt)
            return AsyncThrowingStream { c in
                let task = Task {
                    c.yield(Data(FakeClaude.initLine(tools: []).utf8))
                    while !self.isOpen {
                        try? await Task.sleep(for: .milliseconds(10))
                        if Task.isCancelled { return }
                    }
                    c.yield(Data(FakeClaude.result(self.reply, cost: self.cost).utf8))
                    c.finish()
                }
                c.onTermination = { _ in task.cancel() }
            }
        }
    }
}

/// actor をまたぐ処理の重なり（docs/decisions/2026-11-30_meeting-minutes.md「レビューの指摘を直して決めたこと」の「音とエンジン」）
@Suite struct EngineRaceTests {
    let temp: TempRoot
    let store: MeetingStore
    let clock = TestClock(Date(timeIntervalSince1970: 1_794_456_306))

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    func coordinator(_ process: @escaping AdvisorProcess, steps: FakeFinalizeSteps = FakeFinalizeSteps(), recognize: @escaping Recognize = scriptedRecognizer) -> MeetingCoordinator {
        let clock = self.clock
        return MeetingCoordinator(environment: MeetingCoordinator.Environment(
            store: store, now: { clock.now }, makeSource: { _, _ in PushSource() }, recognize: recognize,
            resolveClaude: { ("/bin/claude", ["PATH": "/bin"]) }, homeDirectory: "/h",
            advisorProcess: process, finalizeSteps: steps
        ))
    }

    func finalized() throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        meta.endedAt = clock.now.addingTimeInterval(600)
        meta.finalize = .done
        try store.save(meta)
        let utterances = [Utterance(speaker: .me, start: 1, end: 2, text: "始めます")]
        try store.write(Data(try utterances.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        return meta
    }

    @Test func 別々のactorから同時に費用を足しても消えない() async throws {
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        let store = self.store
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<200 {
                group.addTask { _ = try? store.update(meta.id) { $0.addCost(0.5) } }
            }
        }
        #expect(try store.meta(meta.id).costUSD == 100)
    }

    @Test func 二の待ちか途中の会議への質問は断る() async throws {
        let gate = AsyncStream<Void> { _ in }
        let c = coordinator(FakeClaude.hanging(), steps: FakeFinalizeSteps(gate: gate))
        let meta = try finalized()
        try store.write(Data([1]), to: meta.id, .audioMic)
        await c.refinalize(meta.id)
        await #expect(throws: ChatFailure.finalizing) { try await c.ask(meta.id, question: "q") }
        await c.finalizer.cancelAll()
    }

    @Test func 止めている途中の会議は消す問う名前を付けるを断る() async throws {
        let c = coordinator(FakeClaude.hanging(), recognize: slowRecognizer(delay: .milliseconds(500)))
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let id = try #require(await c.meetings().first?.id)
        let stopping = Task { await c.stop(.user) }
        #expect(await eventually { await c.isStopInProgress })
        await #expect(throws: MeetingStore.Failure.busy) { try await c.delete(id) }
        await #expect(throws: ChatFailure.stopping) { try await c.ask(id, question: "q") }
        await #expect(throws: MeetingStore.Failure.busy) { try await c.setSpeakerNames(id, SpeakerNames()) }
        await #expect(throws: MeetingStore.Failure.busy) { try await c.discardAudio(id) }
        await stopping.value
        for await _ in stream {}
        await c.shutdown()
    }

    @Test func 消している途中は質問を押さえ消し終えたら放す() async throws {
        let c = coordinator(FakeClaude.hanging())
        let meta = try finalized()
        try await c.delete(meta.id)
        #expect(store.exists(meta.id, .meta) == false)
        let other = try finalized()
        #expect(await c.chat.hold(other.id))
        await #expect(throws: MeetingStore.Failure.busy) { try await c.delete(other.id) }
        await c.chat.release(other.id)
        // 断った削除は質問の押さえを残さない
        #expect(await c.chat.hold(other.id))
        await c.chat.release(other.id)
        try await c.delete(other.id)
    }

    @Test func 終了は走っている質問が止まって費用を書き終えるまで待つ() async throws {
        let terminated = Collected<AdvisorStage?>()
        let c = coordinator(FakeClaude.hanging(terminated: terminated))
        let meta = try finalized()
        let id = meta.id
        let asking = Task { try await c.ask(id, question: "q") }
        #expect(await eventually { await c.chat.hasStage(id) })
        await c.shutdown()
        // 待たずに読んでも、止めた段の上限額が足してある
        #expect(try store.meta(id).costUSD == AdvisorStage.chat.spec.maxBudgetUSD)
        #expect(terminated.values.count == 1)
        await #expect(throws: ChatFailure.interrupted) { try await asking.value }
        await #expect(throws: ChatFailure.interrupted) { try await c.ask(id, question: "q") }
    }
}
