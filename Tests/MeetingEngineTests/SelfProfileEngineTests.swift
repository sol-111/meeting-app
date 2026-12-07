import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

extension MeetingCoordinatorTests {
    @Test func 自分の名前を変えると記録を読むたびに入りtxtを書き直す() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        var meta = try store.create(setup: MeetingSetup(scene: .web), at: Date())
        meta.finalize = .done
        meta.speakerNames = SpeakerNames([.me: "前に付けた名前"])
        try store.save(meta)
        let lines = [Utterance(speaker: .me, start: 0, end: 1, text: "はい")]
        try store.write(Data(try lines.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        try store.writeTranscriptText(store.meta(meta.id))
        let before = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(before.contains("自分") && !before.contains("前に付けた名前"))

        let rewritten = try await c.saveSelfName("  清野 ")
        #expect(rewritten == 1)
        #expect(store.preferences().selfName == "清野")
        #expect(try store.meta(meta.id).speakerNames.selfName == "清野")
        #expect(store.list().first?.meta.speakerNames.name(for: .me, .final) == "清野")
        let after = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(after.contains("清野"))
        // 会議の記録には設定の名前を書かない
        let raw = String(decoding: try store.read(meta.id, .meta), as: UTF8.self)
        #expect(raw.contains("清野") == false)

        #expect(try await c.saveSelfName("") == 1)
        #expect(store.preferences().selfName == nil)
    }

    @Test func アイコンは置き場の根に置き外せる() throws {
        #expect(store.avatar() == nil)
        try store.saveAvatar(Data([1, 2, 3]))
        #expect(store.avatar() == Data([1, 2, 3]))
        #expect(store.avatarURL.lastPathComponent == "avatar.jpg")
        #expect(store.avatarURL.deletingLastPathComponent().lastPathComponent == "profile")
        try store.removeAvatar()
        #expect(store.avatar() == nil)
        try store.removeAvatar()
    }
}
