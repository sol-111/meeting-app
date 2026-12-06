import Foundation
@testable import MeetingDomain
import Testing

@Suite struct GlossaryUndoTests {
    @Test func 取り込みを戻すと足した形だけ外し_新しい語は形が残らなければ消す() {
        let previous = Glossary(global: [GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])])
        let picks = [
            GlossaryPick(wrong: "そらんさす", correct: "Solanthus"),
            GlossaryPick(wrong: "ソランサス", correct: "Solanthus"),
            GlossaryPick(wrong: "クロードコード", correct: "Claude Code"),
        ]
        let imported = GlossaryCandidates.importing(picks, into: previous, scope: .global)
        #expect(imported.global == [
            GlossaryEntry(term: "Solanthus", variants: ["ソランサス", "そらんさす"]),
            GlossaryEntry(term: "Claude Code", variants: ["クロードコード"]),
        ])
        #expect(GlossaryCandidates.reverting(picks, in: imported, scope: .global, before: previous) == previous)
    }

    @Test func 取り込みのあとで手で足した形と語は残す() {
        let previous = Glossary()
        let picks = [GlossaryPick(wrong: "クロードコード", correct: "Claude Code")]
        var imported = GlossaryCandidates.importing(picks, into: previous, scope: .tag("acme"))
        imported = imported.upserting(GlossaryEntry(term: "Claude Code", variants: ["クロードコード", "くろーどこーど"]), in: .tag("acme"))
        imported = imported.upserting(GlossaryEntry(term: "X"), in: .global)
        let reverted = GlossaryCandidates.reverting(picks, in: imported, scope: .tag("acme"), before: previous)
        #expect(reverted.tags["acme"] == [GlossaryEntry(term: "Claude Code", variants: ["くろーどこーど"])])
        #expect(reverted.global == [GlossaryEntry(term: "X")])
        // ほかの欄の同じ語には触らない・使えない語は飛ばす
        let other = Glossary(global: [GlossaryEntry(term: "Claude Code", variants: ["クロードコード"])])
        #expect(GlossaryCandidates.reverting(picks + [GlossaryPick(wrong: "", correct: "")], in: other, scope: .tag("acme"), before: previous) == other)
    }

    @Test func 語を別の欄へ移し_移す先の同じ語には形を合わせる() {
        let glossary = Glossary(
            global: [GlossaryEntry(term: "Claude", variants: ["クロード"]), GlossaryEntry(term: "A")],
            tags: ["acme": [GlossaryEntry(term: "Claude", variants: ["くろーど"])]]
        )
        let moved = glossary.moving("Claude", from: .global, to: .tag("acme"))
        #expect(moved.global == [GlossaryEntry(term: "A")])
        #expect(moved.tags["acme"] == [GlossaryEntry(term: "Claude", variants: ["くろーど", "クロード"])])
        let back = glossary.moving("A", from: .global, to: .tag("new"))
        #expect(back.tags["new"] == [GlossaryEntry(term: "A")])
        #expect(glossary.moving("無い", from: .global, to: .tag("acme")) == glossary)
        #expect(glossary.moving("Claude", from: .global, to: .global) == glossary)
        // 最後の語を移すとタグの欄ごと消える
        #expect(glossary.moving("Claude", from: .tag("acme"), to: .global).tags["acme"] == nil)
    }

    @Test func 前の辞書に戻しても読めなかった語は今のものを残す() throws {
        let raw = #"{"global":[{"term":"A"},{"oops":1}],"tags":{}}"#
        let current = try Glossary.decode(Data(raw.utf8)).glossary
        let previous = Glossary(global: [GlossaryEntry(term: "B")])
        let restored = current.restoring(previous)
        #expect(restored.global == [GlossaryEntry(term: "B")])
        let written = String(decoding: try Glossary.encode(restored), as: UTF8.self)
        #expect(written.contains("oops"))
    }
}
