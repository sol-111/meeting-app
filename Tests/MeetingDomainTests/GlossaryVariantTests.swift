import Foundation
@testable import MeetingDomain
import Testing

@Suite struct GlossaryVariantTests {
    @Test func 短い語の表記を含む誤りの形も置き換える() {
        let r = GlossaryReplace([
            GlossaryEntry(term: "Claude", variants: ["クロード"]),
            GlossaryEntry(term: "Claude Code", variants: ["Claude コード"]),
        ])
        #expect(r.apply("Claude コードで直す") == "Claude Codeで直す")
        // 置き換えた表記を含む誤りの形も、続けて置き換える（2 回通しても変わらない）
        #expect(r.apply("クロード コードで直す") == "Claude Codeで直す")
        #expect(r.apply("Claude だけ") == "Claude だけ")
        #expect(r.apply(r.apply("クロード コード")) == r.apply("クロード コード"))
    }

    @Test func 表記に一部だけ重なる誤りの形や表記そのものの誤りの形は置き換えない() {
        let r = GlossaryReplace([
            GlossaryEntry(term: "Claude Code", variants: []),
            GlossaryEntry(term: "CC", variants: ["Claude C"]),
            GlossaryEntry(term: "Sonnet", variants: ["Claude"]),
        ])
        // 「Claude C」は「Claude Code」の途中なので置き換えない。誤りの形「Claude」も表記の中なので置き換えない
        #expect(r.apply("Claude Code") == "Claude Code")
    }

    @Test func 読めなかった語は書くときに元の欄へ戻す() throws {
        let messy = Data("""
        {"global":[{"term":"Claude","variants":["クロード"]},{"term":3},{"variants":["x"]}],
         "tags":{"acme":[{"term":"Chinowa"},{"term":""}],"  ":[{"term":"y"}]}}
        """.utf8)
        let (read, dropped) = try Glossary.decode(messy)
        #expect(dropped == 4)
        let changed = read.upserting(GlossaryEntry(term: "Sonnet"), in: .global).removing("Chinowa", in: .tag("acme"))
        let (again, droppedAgain) = try Glossary.decode(Glossary.encode(changed))
        #expect(droppedAgain == 4)
        #expect(again.global.map(\.term) == ["Claude", "Sonnet"])
        #expect(again.tags["acme"] == nil)
        let raw = try JSONSerialization.jsonObject(with: Glossary.encode(changed)) as? [String: Any]
        let global = raw?["global"] as? [[String: Any]]
        #expect(global?.count == 4)
        #expect((raw?["tags"] as? [String: Any])?.keys.sorted() == ["  ", "acme"])
    }
}
