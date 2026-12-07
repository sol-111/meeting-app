import Foundation
import Testing
@testable import TranscriptDomain

/// 設定の自分の名前（全部の会議で共通）と、自分の話者の見分け
@Suite struct SelfNameTests {
    let speaker2 = SpeakerLabel(channel: .inPerson, number: 2)
    let speaker3 = SpeakerLabel(channel: .inPerson, number: 3)
    let remote1 = SpeakerLabel(channel: .remote, number: 1)

    @Test func マイクの話者は設定の名前で出し会議ごとの自分の名前は使わない() {
        var names = SpeakerNames([.me: "前に付けた名前", remote1: "佐藤"])
        #expect(names.name(for: .me, .final) == "自分")
        names.selfName = "清野"
        #expect(names.name(for: .me, .final) == "清野")
        #expect(names.name(for: remote1, .final) == "佐藤")
        names.selfName = "   "
        #expect(names.name(for: .me, .final) == "自分")
    }

    @Test func 対面で自分の印が付いた話者も設定の名前で出す() {
        var names = SpeakerNames([speaker2: "自分", speaker3: "鈴木"], selfName: "清野")
        #expect(names.isSelf(speaker2))
        #expect(names.isSelf(speaker3) == false)
        #expect(names.name(for: speaker2, .final) == "清野")
        // 相手（Web 会議の相手）に「自分」と書いても自分にはしない（声で見分ける対象ではない）
        names.set(remote1, "自分")
        #expect(names.isSelf(remote1) == false)
    }

    @Test func 自分は1つの会議に1人で付け替えると前の印は外れる() {
        var names = SpeakerNames([speaker2: "自分", speaker3: "鈴木"])
        names.markSelf(speaker3)
        #expect(names.isSelf(speaker3))
        #expect(names.isSelf(speaker2) == false)
        #expect(names.names[speaker2] == nil)
        names.markSelf(remote1)
        #expect(names.isSelf(remote1) == false)
    }

    @Test func 設定の名前は会議の記録に書かない() throws {
        let names = SpeakerNames([speaker2: "自分"], selfName: "清野")
        let data = try JSONEncoder().encode(names)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("清野") == false)
        let back = try JSONDecoder().decode(SpeakerNames.self, from: data)
        #expect(back.selfName == nil)
        #expect(back.names == names.names)
    }
}
