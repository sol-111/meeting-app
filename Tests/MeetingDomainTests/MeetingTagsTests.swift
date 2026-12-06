import Foundation
@testable import MeetingDomain
import Testing

@Suite struct MeetingTagsTests {
    @Test func 名前を整える() {
        #expect(MeetingTags.normalize("  定例 ") == "定例")
        #expect(MeetingTags.normalize("") == nil)
        #expect(MeetingTags.normalize("   ") == nil)
        #expect(MeetingTags.normalize("a\nb") == nil)
        #expect(MeetingTags.normalize("a\tb") == nil)
        #expect(MeetingTags.normalize(String(repeating: "あ", count: MeetingTags.maxLength)) != nil)
        #expect(MeetingTags.normalize(String(repeating: "あ", count: MeetingTags.maxLength + 1)) == nil)
    }

    @Test func 選べるタグは作ったタグを名前の順に並べ同じ名前は1つにする() {
        let tags = MeetingTags.available(custom: ["採用", "acme", "定例", "acme"])
        // 名前の順（定 U+5B9A < 採 U+63A1）
        #expect(tags == ["acme", "定例", "採用"])
    }

    @Test func 入力の候補は前方一致を先にまだ付けていないものを出す() {
        let available = ["acme", "zeta", "定例", "社内定例", "採用"]
        #expect(MeetingTags.suggestions("定", available: available, selected: []) == ["定例", "社内定例"])
        #expect(MeetingTags.suggestions("定例", available: available, selected: ["定例"]) == ["社内定例"])
        #expect(MeetingTags.suggestions(" AC ", available: available, selected: []) == ["acme"])
        #expect(MeetingTags.suggestions("", available: available, selected: ["acme"], limit: 2) == ["zeta", "定例"])
        #expect(MeetingTags.suggestions("無い", available: available, selected: []).isEmpty)
    }

    @Test func 同じ名前が無ければ作れる() {
        #expect(MeetingTags.creatable(" 採用 ", available: ["acme"]) == "採用")
        #expect(MeetingTags.creatable("acme", available: ["acme"]) == nil)
        #expect(MeetingTags.creatable("  ", available: []) == nil)
    }

    @Test func 付け外しは付けた順を保つ() {
        #expect(MeetingTags.toggled(["a", "b"], "c") == ["a", "b", "c"])
        #expect(MeetingTags.toggled(["a", "b", "c"], "b") == ["a", "c"])
    }

    @Test func 作ったタグに足すときは重複させない() {
        #expect(MeetingTags.adding("b", to: ["a"]) == ["a", "b"])
        #expect(MeetingTags.adding("a", to: ["a"]) == ["a"])
    }

    @Test func タグのファイルは読むときに使えない名前と重複を落とす() throws {
        let data = Data(#"{"tags":["定例"," 定例 ","","a\nb","採用"]}"#.utf8)
        let decoded = try MeetingTagFile.decode(data)
        #expect(decoded.tags == ["定例", "採用"])
        #expect(decoded.dropped == 3)
        #expect(try MeetingTagFile.decode(MeetingTagFile.encode(["x", "y"])).tags == ["x", "y"])
    }

    @Test func タグを入れる前の会議の記録は案件を1つのタグとして読む() throws {
        let old = Data(#"{"scene":"web","project":"acme","advisorEnabled":false}"#.utf8)
        #expect(try JSONDecoder().decode(MeetingSetup.self, from: old) == MeetingSetup(scene: .web, tags: ["acme"]))
        let none = Data(#"{"scene":"web","advisorEnabled":false}"#.utf8)
        #expect(try JSONDecoder().decode(MeetingSetup.self, from: none).tags.isEmpty)
        // 書くときは tags だけ（project は書かない）
        let written = String(decoding: try JSONEncoder().encode(MeetingSetup(scene: .web, tags: ["acme"])), as: UTF8.self)
        #expect(written.contains("\"project\"") == false)
        #expect(written.contains("\"tags\""))
    }
}
