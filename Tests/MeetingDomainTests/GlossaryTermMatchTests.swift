import Foundation
@testable import MeetingDomain
import Testing

@Suite struct GlossaryTermMatchTests {
    let entries = [
        GlossaryEntry(term: "Solanthus", variants: ["ソランサス", "そらんさす"]),
        GlossaryEntry(term: "Solution Lab", variants: []),
        GlossaryEntry(term: "Claude Code", variants: ["クロードコード"]),
        GlossaryEntry(term: "カナリア", variants: ["かなりや"]),
        GlossaryEntry(term: "ResolveSol", variants: []),
    ]

    @Test func 鍵は大文字小文字_全角半角_ひらがなカタカナ_空白の違いを除く() {
        #expect(GlossaryTermMatch.key(" ＳＯＬＡＮ thus ") == "solanthus")
        #expect(GlossaryTermMatch.key("かなりあ") == GlossaryTermMatch.key("ｶﾅﾘｱ"))
        #expect(GlossaryTermMatch.key("Claude Code") == "claudecode")
    }

    @Test func 揺れを除いて同じ_誤りの形_前方一致_部分一致の順に並ぶ() {
        let found = GlossaryTermMatch.suggestions(for: "sol", in: entries)
        #expect(found.map(\.term) == ["Solanthus", "Solution Lab", "ResolveSol"])
        #expect(found.map(\.kind) == [.prefix, .prefix, .contains])

        let exact = GlossaryTermMatch.suggestions(for: "ｓｏｌａｎｔｈｕｓ", in: entries)
        #expect(exact.first == GlossaryTermSuggestion(term: "Solanthus", variantCount: 2, kind: .same))

        let wrong = GlossaryTermMatch.suggestions(for: "クロードコード", in: entries)
        #expect(wrong == [GlossaryTermSuggestion(term: "Claude Code", variantCount: 1, kind: .variant)])

        #expect(GlossaryTermMatch.suggestions(for: "かなり", in: entries).map(\.term) == ["カナリア"])
    }

    @Test func 空の入力と当たらない入力は候補を出さず_数は上限まで() {
        #expect(GlossaryTermMatch.suggestions(for: "  ", in: entries).isEmpty)
        #expect(GlossaryTermMatch.suggestions(for: "xyz", in: entries).isEmpty)
        let many = (0..<10).map { GlossaryEntry(term: "Term\($0)") }
        #expect(GlossaryTermMatch.suggestions(for: "term", in: many).count == GlossaryTermMatch.suggestionLimit)
    }

    @Test func 保存の結果は揺れを除いて同じ語があれば既存に足し_無ければ新しい語() {
        #expect(GlossaryTermMatch.outcome(term: "solanthus", variants: ["ソラン"], in: entries) == .merge(term: "Solanthus", before: 2, after: 3))
        // 既にある誤りの形は数えない
        #expect(GlossaryTermMatch.outcome(term: "Solanthus", variants: ["ソランサス"], in: entries) == .merge(term: "Solanthus", before: 2, after: 2))
        #expect(GlossaryTermMatch.outcome(term: "Anthropic", variants: [], in: entries) == .new)
        #expect(GlossaryTermMatch.outcome(term: "  ", variants: [], in: entries) == nil)
    }

    @Test func 直している語は自分自身には当てず_別の語に寄せると自分の誤りの形も数える() {
        #expect(GlossaryTermMatch.outcome(term: "SOLANTHUS", variants: ["ソランサス"], in: entries, editing: "Solanthus") == .new)
        #expect(
            GlossaryTermMatch.outcome(term: "solanthus", variants: ["くろーど"], in: entries, editing: "Claude Code")
                == .merge(term: "Solanthus", before: 2, after: 4)
        )
    }

    @Test func 足すときは揺れだけ違う既存の語の表記にまとめる() {
        let glossary = Glossary(global: entries)
        let next = glossary.upserting(GlossaryEntry(term: "solanthus", variants: ["ソラン"]), in: .global)
        #expect(next.global.count == entries.count)
        #expect(next.global.first == GlossaryEntry(term: "Solanthus", variants: ["ソランサス", "そらんさす", "ソラン"]))
    }

    @Test func 自分の表記の大文字小文字だけを直すときはまとめずに置き換える() {
        let glossary = Glossary(global: [GlossaryEntry(term: "solanthus", variants: ["ソランサス"])])
        let next = glossary.upserting(GlossaryEntry(term: "Solanthus", variants: ["ソランサス"]), in: .global, replacing: "solanthus")
        #expect(next.global == [GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])])
    }

    @Test func 誤りの候補の取り込みと元に戻しも揺れだけ違う既存の語に当たる() {
        let before = Glossary(global: [GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])])
        let picks = [GlossaryPick(wrong: "そらんさす", correct: "SOLANTHUS")]
        let imported = GlossaryCandidates.importing(picks, into: before, scope: .global)
        #expect(imported.global == [GlossaryEntry(term: "Solanthus", variants: ["ソランサス", "そらんさす"])])
        let reverted = GlossaryCandidates.reverting(picks, in: imported, scope: .global, before: before)
        #expect(reverted.global == before.global)
    }
}
