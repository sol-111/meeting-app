import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

@Suite struct GlossaryCandidatesEngineTests {
    let temp: TempRoot
    let store: MeetingStore
    let clock = TestClock(Date(timeIntervalSince1970: 1_794_456_306))

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    /// 誤りの候補の段に `reply` を返す偽の claude
    static func claude(cost: Double = 0.02, _ reply: @escaping @Sendable (String) -> String) -> FakeClaude {
        FakeClaude { _, prompt in
            guard prompt.contains("校正係") else { return [] }
            return [FakeClaude.initLine(tools: []), FakeClaude.result(reply(prompt), cost: cost)]
        }
    }

    func coordinator(_ process: AdvisorProcess?) -> MeetingCoordinator {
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
            finalizeSteps: FakeFinalizeSteps()
        ))
    }

    @discardableResult
    func meeting(finalized: Bool = true, texts: [String] = ["クロードコードを入れました", "ソランサスの件です"]) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: .web, tags: ["acme"]), at: clock.now.addingTimeInterval(-86_400))
        meta.endedAt = meta.startedAt.addingTimeInterval(600)
        meta.finalize = finalized ? .done : .pending
        try store.save(meta)
        // 自分の名前は設定（全部の会議で共通）
        try store.updatePreferences { $0.selfName = "清水" }
        let utterances = texts.enumerated().map { Utterance(speaker: .me, start: Double($0.offset * 60), end: Double($0.offset * 60 + 5), text: $0.element) }
        try store.write(Data(try utterances.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, finalized ? .transcript : .liveTranscript)
        return meta
    }

    @Test func Haikuで探し結果と費用を残し開き直しでは呼ばない() async throws {
        let fake = Self.claude { _ in #"{"items":[{"wrong":"クロードコード","correct":"Claude Code"},{"wrong":"作り話","correct":"X"}]}"# }
        let c = coordinator(fake.process)
        let meta = try meeting()
        _ = try store.saveGlossary(Glossary(global: [GlossaryEntry(term: "Solanthus")]))
        #expect(c.glossaryCandidates(meta.id) == nil)

        let found = try await c.findGlossaryCandidates(meta.id)
        #expect(found.items == [GlossaryCandidate(wrong: "クロードコード", correct: "Claude Code", lines: [1], context: "クロードコードを入れました")])
        #expect(found.costUSD == 0.02)
        #expect(try store.meta(meta.id).costUSD == 0.02)
        let call = try #require(fake.recorded.first)
        let args = call.launch.arguments
        #expect(args[try #require(args.firstIndex(of: "--model")) + 1] == "haiku")
        #expect(args[try #require(args.firstIndex(of: "--max-budget-usd")) + 1] == "1.0")
        #expect(args.contains("--json-schema"))
        #expect(call.prompt.contains("[#1 00:00:00] 自分（清水）: クロードコードを入れました"))
        #expect(call.prompt.contains("Solanthus"))

        // 残した結果を読む（Claude は呼ばない）
        #expect(c.glossaryCandidates(meta.id) == found)
        #expect(fake.recorded.count == 1)
    }

    @Test func 取り込むと辞書に入り_transcript_txtと画面に当て直し_残した候補から外れる() async throws {
        let fake = Self.claude { _ in #"{"items":[{"wrong":"クロードコード","correct":"Claude Code"},{"wrong":"ソランサス","correct":"Solanthus"}]}"# }
        let c = coordinator(fake.process)
        let meta = try meeting()
        try store.writeTranscriptText(meta)
        _ = try await c.findGlossaryCandidates(meta.id)

        let result = try await c.importGlossaryCandidates(meta.id, [GlossaryPick(wrong: "クロードコード", correct: "Claude Code")], scope: .tag("acme"))
        #expect(result.glossary.tags["acme"] == [GlossaryEntry(term: "Claude Code", variants: ["クロードコード"])])
        #expect(try store.glossary() == result.glossary)
        #expect(result.detail.lines.first?.utterance.text == "Claude Codeを入れました")
        let text = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(text.contains("Claude Codeを入れました"))
        #expect(c.glossaryCandidates(meta.id)?.items.map(\.wrong) == ["ソランサス"])
        #expect(result.previous == Glossary())

        // 元に戻すと辞書から外し、transcript.txt と画面に当て直す
        let reverted = try await c.revertGlossaryImport(
            meta.id, [GlossaryPick(wrong: "クロードコード", correct: "Claude Code")], scope: .tag("acme"), previous: try #require(result.previous)
        )
        #expect(reverted.glossary == Glossary())
        #expect(try store.glossary() == Glossary())
        #expect(reverted.detail.lines.first?.utterance.text == "クロードコードを入れました")
        let undone = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(undone.contains("クロードコードを入れました"))
        await #expect(throws: MeetingStore.Failure.notFound) {
            try await c.revertGlossaryImport("missing", [], scope: .global, previous: Glossary())
        }
        _ = try await c.importGlossaryCandidates(meta.id, [GlossaryPick(wrong: "クロードコード", correct: "Claude Code")], scope: .tag("acme"))

        // 今後出さない
        try c.ignoreGlossaryCandidate("ソランサス")
        #expect(store.glossaryIgnored() == ["ソランサス"])
        #expect(c.glossaryCandidates(meta.id)?.items == [])
        _ = try await c.findGlossaryCandidates(meta.id)
        #expect(c.glossaryCandidates(meta.id)?.items == [])
    }

    @Test func 確定版が無い会議とclaudeが無いときは探さない() async throws {
        let unfinished = try meeting(finalized: false)
        let fake = Self.claude { _ in #"{"items":[]}"# }
        await #expect(throws: ChatFailure.emptyTranscript) { try await coordinator(fake.process).findGlossaryCandidates(unfinished.id) }
        let done = try meeting()
        await #expect(throws: ChatFailure.claudeNotFound) { try await coordinator(nil).findGlossaryCandidates(done.id) }
        await #expect(throws: ChatFailure.notFound) { try await coordinator(fake.process).findGlossaryCandidates("missing") }
        #expect(fake.recorded.isEmpty)
    }

    @Test func 読めない答えは失敗にして費用だけ数える() async throws {
        let fake = Self.claude(cost: 0.05) { _ in "すみません" }
        let c = coordinator(fake.process)
        let meta = try meeting()
        await #expect(throws: ChatFailure.stage(.unreadableReply)) { try await c.findGlossaryCandidates(meta.id) }
        #expect(try store.meta(meta.id).costUSD == 0.05)
        #expect(c.glossaryCandidates(meta.id) == nil)
    }
}
