import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

@Suite struct GlossaryStoreTests {
    let temp: TempRoot
    let store: MeetingStore

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    @Test func 無ければ空で書いたら読め壊れていれば投げて置き換えない() throws {
        #expect(try store.glossary() == Glossary())
        let glossary = Glossary(global: [GlossaryEntry(term: "Claude", variants: ["クロード"])], tags: ["acme": [GlossaryEntry(term: "Chinowa", variants: ["ちのわ"])]])
        try store.saveGlossary(glossary)
        #expect(try store.glossary() == glossary)
        #expect(store.glossaryReplace(for: ["acme"]).apply("クロードとちのわ") == "ClaudeとChinowa")
        #expect(store.glossaryReplace(for: []).apply("ちのわ") == "ちのわ")

        try Data("{".utf8).write(to: store.glossaryURL)
        #expect(throws: MeetingStore.Failure.unreadable) { try store.glossary() }
        #expect(store.glossaryReplace(for: ["acme"]).isEmpty)
    }

    @Test func 書けなければ投げる() throws {
        let blocked = MeetingStore(root: temp.url.appending(path: "file"))
        try Data().write(to: blocked.root)
        #expect(throws: MeetingStore.Failure.write) { try blocked.saveGlossary(Glossary()) }
    }

    @Test func 確定版のtranscript_txtは辞書で直し発言の記録は機械の出力のまま() async throws {
        var meta = try store.create(setup: MeetingSetup(scene: .inPerson, tags: ["acme"]), at: Date())
        meta.endedAt = Date()
        try store.save(meta)
        let recorder = try ChannelRecorder(track: .mic, fileURL: store.url(meta.id, .audioMic))
        recorder.append(try #require(toneBuffer(seconds: 1, amplitude: 0)), startSeconds: 0)
        recorder.close()
        try store.saveGlossary(Glossary(tags: ["acme": [GlossaryEntry(term: "確定版", variants: ["確定した"])]]))

        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps())
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self).hasSuffix(": 確定版文"))
        #expect(try store.transcript(meta.id).map(\.text) == ["確定した文"])
    }
}

extension MeetingCoordinatorTests {
    @Test func 録音では辞書の語を認識に渡し画面とtranscript_txtを直してjsonlは残す() async throws {
        try store.saveGlossary(Glossary(
            global: [GlossaryEntry(term: "御見積", variants: ["見積もり"])],
            tags: ["acme": [GlossaryEntry(term: "Chinowa")]]
        ))
        let passed = Collected<[String]>()
        let recognize: Recognize = { input, context in
            passed.append(context.terms)
            return scriptedRecognizer(input, context)
        }
        let mic = PushSource()
        // ② は始めずに失敗させる（① から書いた transcript.txt を見るため）
        let c = coordinator(mic: mic, remote: PushSource(), steps: FakeFinalizeSteps(failAt: .modelsMissing), recognize: recognize)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, tags: ["acme"]))
        let (events, watcher) = collect(stream)
        #expect(await eventually { !passed.values.isEmpty })
        #expect(passed.values.first == ["御見積", "Chinowa"])
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
        await c.finalizer.waitUntilIdle()
        let shown = events.values.compactMap { if case let .utterance(u) = $0 { u.text } else { nil } }
        #expect(shown == ["御見積を作り直しますがいかがでしょうか"])
        let id = try #require(store.list().first?.id)
        #expect(try store.transcript(id).map(\.text) == ["見積もりを作り直しますがいかがでしょうか"])
        #expect(String(decoding: try store.read(id, .transcriptText), as: UTF8.self).contains("御見積を作り直します"))
        #expect(await c.transcript(id).map(\.text) == ["御見積を作り直しますがいかがでしょうか"])

        try await c.setSpeakerNames(id, SpeakerNames([SpeakerLabel(channel: .inPerson, number: nil): "山田"]))
        #expect(String(decoding: try store.read(id, .transcriptText), as: UTF8.self).contains("御見積を作り直します"))
    }

    @Test func 辞書の読み書き() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let glossary = Glossary(global: [GlossaryEntry(term: "Claude")])
        #expect(try await c.updateGlossary { $0.upserting(GlossaryEntry(term: "Claude"), in: .global) } == glossary)
        #expect(try c.glossary() == glossary)
        try Data("{".utf8).write(to: store.glossaryURL)
        await #expect(throws: MeetingStore.Failure.unreadable) { try await c.updateGlossary { _ in Glossary() } }
        #expect(String(decoding: try Data(contentsOf: store.glossaryURL), as: UTF8.self) == "{")
    }

    @Test func 記録を読めない会議の文字起こしは辞書を当てずに空を返す() async {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        #expect(await c.transcript("2000-01-01_000000").isEmpty)
    }
}
