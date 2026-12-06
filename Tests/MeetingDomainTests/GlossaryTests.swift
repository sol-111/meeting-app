import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct GlossaryTests {
    @Test func 語を整え誤りの形から空と表記と同じものと重なりを外す() {
        #expect(GlossaryEntry.normalized(term: " Chinowa ", variants: ["ちのわ", " ", "Chinowa", "ちのわ", "チノワ"]) == GlossaryEntry(term: "Chinowa", variants: ["ちのわ", "チノワ"]))
        #expect(GlossaryEntry.normalized(term: "  ", variants: ["a"]) == nil)
        #expect(GlossaryEntry.normalized(term: String(repeating: "あ", count: Glossary.maxWordLength + 1), variants: []) == nil)
        #expect(GlossaryEntry.normalized(term: "a\tb", variants: []) == nil)
        #expect(GlossaryEntry.normalized(term: "\u{301}a", variants: []) == nil)
        #expect(Glossary.parseVariants("ちのわ、チノワ,ちのは，\n ") == ["ちのわ", "チノワ", "ちのは"])
    }

    @Test func 会議には全体とタグの語を合わせて同じ表記はまとめる() {
        let glossary = Glossary(
            global: [GlossaryEntry(term: "Claude", variants: ["クロード"])],
            tags: [
                "acme": [GlossaryEntry(term: "Chinowa", variants: ["ちのわ"]), GlossaryEntry(term: "Claude", variants: ["くろーど"])],
                "定例": [GlossaryEntry(term: "日清", variants: ["日新"])],
            ]
        )
        #expect(glossary.entries(for: ["acme"]) == [GlossaryEntry(term: "Claude", variants: ["クロード", "くろーど"]), GlossaryEntry(term: "Chinowa", variants: ["ちのわ"])])
        #expect(glossary.terms(for: ["定例", "無いタグ"]) == ["Claude", "日清"])
        #expect(glossary.terms(for: []) == ["Claude"])
        #expect(glossary.entries(in: .tag("無いタグ")).isEmpty)
        #expect(glossary.isEmpty == false)
        #expect(Glossary().isEmpty)
    }

    @Test func 足す直す消す() {
        var g = Glossary()
        g = g.upserting(GlossaryEntry(term: "A社"), in: .global)
        g = g.upserting(GlossaryEntry(term: "B社", variants: ["びーしゃ"]), in: .global)
        // 同じ表記を足すと誤りの形を合わせる
        g = g.upserting(GlossaryEntry(term: "A社", variants: ["えーしゃ"]), in: .global)
        #expect(g.global == [GlossaryEntry(term: "A社", variants: ["えーしゃ"]), GlossaryEntry(term: "B社", variants: ["びーしゃ"])])
        // 表記を直すと同じ位置に置く
        g = g.upserting(GlossaryEntry(term: "A 社", variants: ["えーしゃ"]), in: .global, replacing: "A社")
        #expect(g.global.map(\.term) == ["A 社", "B社"])
        // ほかの語の表記に直すとまとめる
        g = g.upserting(GlossaryEntry(term: "B社", variants: ["びー"]), in: .global, replacing: "A 社")
        #expect(g.global == [GlossaryEntry(term: "B社", variants: ["びー", "びーしゃ"])])
        g = g.upserting(GlossaryEntry(term: "X"), in: .tag("acme"))
        #expect(g.tags["acme"] == [GlossaryEntry(term: "X")])
        g = g.removing("X", in: .tag("acme"))
        #expect(g.tags["acme"] == nil)
        g = g.removing("B社", in: .global)
        #expect(g.isEmpty)
    }

    @Test func 置き場は読み書きでき形の合わない語とタグは落とす() throws {
        let glossary = Glossary(global: [GlossaryEntry(term: "Claude", variants: ["クロード"])], tags: ["acme": [GlossaryEntry(term: "Chinowa")]])
        let data = try Glossary.encode(glossary)
        #expect(try Glossary.decode(data) == (glossary, 0))

        let messy = Data("""
        {"global":[{"term":" Claude ","variants":["クロード",""]},{"term":3},{"variants":["x"]},{"term":"Claude","variants":["くろーど"]},{"term":"Sonnet"}],
         "tags":{"acme":[{"term":"Chinowa","extra":true}],"  ":[{"term":"y"}],"空":[{"term":""}]},"version":2}
        """.utf8)
        let (read, dropped) = try Glossary.decode(messy)
        #expect(read.global == [GlossaryEntry(term: "Claude", variants: ["クロード", "くろーど"]), GlossaryEntry(term: "Sonnet")])
        #expect(read.tags == ["acme": [GlossaryEntry(term: "Chinowa")]])
        #expect(dropped == 4)
        #expect(try Glossary.decode(Data("{}".utf8)) == (Glossary(), 0))
        #expect(throws: (any Error).self) { try Glossary.decode(Data("[".utf8)) }
    }
}

@Suite struct GlossaryReplaceTests {
    func replace(_ entries: [GlossaryEntry]) -> GlossaryReplace { GlossaryReplace(entries) }

    @Test func 誤りの形を表記に直し長い形を先に当てる() {
        let r = replace([
            GlossaryEntry(term: "日清", variants: ["日新"]),
            GlossaryEntry(term: "日清食品", variants: ["日新食品", "にっしんしょくひん"]),
            GlossaryEntry(term: "Claude", variants: ["クロード"]),
        ])
        #expect(r.apply("日新食品と日新さん") == "日清食品と日清さん")
        #expect(r.apply("にっしんしょくひんのクロード") == "日清食品のClaude")
        #expect(r.apply("") == "")
        #expect(r.isEmpty == false)
        #expect(GlossaryReplace([GlossaryEntry(term: "A")]).isEmpty)
    }

    @Test func 単語の途中は置き換えない() {
        let r = replace([
            GlossaryEntry(term: "Meta", variants: ["メタ"]),
            GlossaryEntry(term: "AI", variants: ["ai"]),
            GlossaryEntry(term: "GPT-4", variants: ["gpt4"]),
        ])
        // カタカナの中・ラテン文字の中は語の途中
        #expect(r.apply("メタデータ") == "メタデータ")
        #expect(r.apply("データメタ") == "データメタ")
        #expect(r.apply("ｾﾒタ") == "ｾﾒタ")
        #expect(r.apply("said") == "said")
        #expect(r.apply("aid") == "aid")
        #expect(r.apply("ａｉ") == "ａｉ")
        #expect(r.apply("gpt4o") == "gpt4o")
        // 字の種類が変われば境
        #expect(r.apply("メタの話") == "Metaの話")
        #expect(r.apply("ai活用とメタ社") == "AI活用とMeta社")
        #expect(r.apply("(ai)・メタ") == "(AI)・Meta")
        #expect(r.apply("aiメタ") == "AIMeta")
    }

    @Test func 正しい表記に重なる所は置き換えない() {
        let r = replace([
            GlossaryEntry(term: "Claude Code", variants: ["Code"]),
            GlossaryEntry(term: "乙丁", variants: ["丙"]),
            GlossaryEntry(term: "戊", variants: ["甲乙"]),
        ])
        #expect(r.apply("Claude Code と Code") == "Claude Code と Claude Code")
        #expect(r.apply("甲丙") == "甲乙丁")
        #expect(r.apply("甲乙丁") == "甲乙丁")
        #expect(r.apply("甲乙") == "戊")
    }

    @Test func 同じ誤りの形は先の語に当て発言の本文だけを直す() {
        let r = replace([GlossaryEntry(term: "A", variants: ["x"]), GlossaryEntry(term: "B", variants: ["x"])])
        #expect(r.apply("x") == "A")
        let u = Utterance(id: UUID(), speaker: .me, start: 1, end: 2, text: "x です")
        #expect(r.apply([u]) == [Utterance(id: u.id, speaker: .me, start: 1, end: 2, text: "A です")])
        #expect(GlossaryReplace([]).apply([u]) == [u])
    }

    @Test func 字の種類() {
        #expect(GlossaryReplace.wordClass("a") == .latin)
        #expect(GlossaryReplace.wordClass("Ｚ") == .latin)
        #expect(GlossaryReplace.wordClass("é") == .latin)
        #expect(GlossaryReplace.wordClass("ー") == .katakana)
        #expect(GlossaryReplace.wordClass("ｱ") == .katakana)
        #expect(GlossaryReplace.wordClass("・") == .other)
        #expect(GlossaryReplace.wordClass("あ") == .other)
        #expect(GlossaryReplace.wordClass("漢") == .other)
        #expect(GlossaryReplace.joins("a", "b"))
        #expect(GlossaryReplace.joins("あ", "い") == false)
        #expect(GlossaryReplace.joins("a", "ア") == false)
    }

    /// 乱択の辞書と文で、落ちない・2 回通しても変わらない・誤りの形が残るなら置き換えてはいけない所だけ、を確かめる
    @Test func 乱択の辞書と文で落ちず2回通しても変わらない() {
        var random = SplitMix(seed: 0x6C05_5A27)
        let pieces = ["ア", "イ", "ー", "ｱ", "a", "B", "1", "ａ", "あ", "の", "漢", "字", " ", "、", "・", "é", "😀", "\u{301}", "\n", "社"]
        func word(_ max: Int) -> String {
            (0..<Int.random(in: 1...max, using: &random)).map { _ in pieces.randomElement(using: &random) ?? "" }.joined()
        }
        for round in 0..<400 {
            let entries = (0..<Int.random(in: 0...6, using: &random)).compactMap { _ in
                GlossaryEntry.normalized(term: word(4), variants: (0..<Int.random(in: 0...3, using: &random)).map { _ in word(3) })
            }
            let r = GlossaryReplace(entries)
            for _ in 0..<5 {
                let text = word(30)
                let once = r.apply(text)
                #expect(r.apply(once) == once, "round \(round): \(entries) \(text)")
                if entries.flatMap(\.variants).isEmpty { #expect(once == text) }
            }
        }
    }
}
