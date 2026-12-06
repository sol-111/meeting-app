import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

@Suite struct MeetingSearchTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func line(_ number: Int, _ text: String) -> NumberedLine {
        NumberedLine(number: number, utterance: Utterance(id: uid(100 + number), speaker: .me, start: Double(number), end: Double(number) + 1, text: text))
    }

    func doc(_ id: String, daysAgo: Double, tags: [String] = [], title: String? = nil, lines: [String]) -> MeetingSearch.Indexed {
        MeetingSearch.Indexed(MeetingSearchDocument(
            meetingID: id, startedAt: now.addingTimeInterval(-daysAgo * 86_400), tags: tags,
            lines: lines.enumerated().map { line($0.offset + 1, $0.element) }, meetingTitle: title
        ))
    }

    @Test func 大文字小文字と全角半角を揃える() {
        #expect(MeetingSearch.normalize("ＡＢＣ abc") == "abc abc")
        #expect(MeetingSearch.normalize("ｱｲｳｶﾞ") == "アイウガ")
        #expect(MeetingSearch.tokens("Ａcme　見積  acme") == ["acme", "見積"])
        #expect(MeetingSearchQuery(text: "  　").isEmpty)
        #expect(MeetingSearchQuery(tag: "a").isEmpty == false)
        #expect(MeetingSearchQuery(period: .week).isEmpty == false)
    }

    @Test func 題と文字起こしから当たった会議を新しい順に2行まで出す() {
        let docs = [
            doc("old", daysAgo: 10, lines: ["見積もりの話", "別の話"]),
            doc("new", daysAgo: 1, title: "見積の定例", lines: ["始めます", "見積もりを出します", "見積もりは高い", "見積もり"]),
            doc("none", daysAgo: 2, lines: ["関係ない"]),
        ]
        let hits = MeetingSearch.search(MeetingSearchQuery(text: "見積"), in: docs, glossary: Glossary(), now: now)
        #expect(hits.map(\.meetingID) == ["new", "old"])
        let first = hits[0]
        #expect(first.title == "見積の定例")
        // 題が先。題の行は開く行が無い
        #expect(first.snippets == [
            SearchSnippet(text: "見積の定例", line: nil),
            SearchSnippet(text: "見積もりを出します", line: 2),
        ])
        #expect(hits[1].title == nil)
        #expect(hits[1].snippets == [SearchSnippet(text: "見積もりの話", line: 1)])
    }

    @Test func 語はすべて同じ会議に当たるものだけ出す() {
        let docs = [doc("a", daysAgo: 1, title: "採用の定例", lines: ["始めます", "山田さんが資料を送る"])]
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "山田 資料"), in: docs, glossary: Glossary(), now: now).first?.snippets.first
            == SearchSnippet(text: "山田さんが資料を送る", line: 2))
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "採用 始め"), in: docs, glossary: Glossary(), now: now).map(\.meetingID) == ["a"])
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "山田 無い語"), in: docs, glossary: Glossary(), now: now).isEmpty)
    }

    @Test func 辞書の誤りの形で探すと正しい表記に当たる() {
        let glossary = Glossary(global: [GlossaryEntry(term: "Bakupu", variants: ["ばくぷ", "バクプ"])], tags: ["acme": [GlossaryEntry(term: "Acme", variants: ["あくめ"])]])
        let docs = [doc("a", daysAgo: 1, tags: ["acme"], lines: ["BAKUPU の件", "acme 社"]), doc("b", daysAgo: 2, lines: ["acme 社"])]
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "ﾊﾞｸﾌﾟ"), in: docs, glossary: glossary, now: now).map(\.meetingID) == ["a"])
        // タグの語は、そのタグの会議だけで正しい表記に直す
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "あくめ"), in: docs, glossary: glossary, now: now).map(\.meetingID) == ["a"])
        #expect(MeetingSearch.needles("ばくぷ", glossary: glossary.global) == ["ばくぷ", "bakupu"])
        #expect(MeetingSearch.needles("x", glossary: glossary.global) == ["x"])
    }

    @Test func タグと期間で絞り語が無ければ絞った会議を行なしで出す() {
        let docs = [doc("a", daysAgo: 1, tags: ["定例"], lines: ["x"]), doc("b", daysAgo: 40, tags: ["定例"], lines: ["x"]), doc("c", daysAgo: 1, lines: ["x"])]
        #expect(MeetingSearch.search(MeetingSearchQuery(tag: "定例"), in: docs, glossary: Glossary(), now: now).map(\.meetingID) == ["a", "b"])
        #expect(MeetingSearch.search(MeetingSearchQuery(tag: "定例", period: .month), in: docs, glossary: Glossary(), now: now).map(\.meetingID) == ["a"])
        #expect(MeetingSearch.search(MeetingSearchQuery(text: "x", period: .week), in: docs, glossary: Glossary(), now: now).map(\.meetingID) == ["c", "a"])
        #expect(MeetingSearch.search(MeetingSearchQuery(tag: "定例"), in: docs, glossary: Glossary(), now: now).allSatisfy { $0.snippets.isEmpty })
        #expect(MeetingSearch.search(MeetingSearchQuery(), in: docs, glossary: Glossary(), now: now).isEmpty)
        #expect(SearchPeriod.allCases.map(\.days) == [nil, 7, 30, 90, 365])
    }

    @Test func 長い行は当たった所の前後で切る() {
        let text = String(repeating: "あ", count: 100) + "見積" + String(repeating: "い", count: 100)
        let cut = MeetingSearch.excerpt(text, around: "見積")
        #expect(cut.hasPrefix("…") && cut.hasSuffix("…"))
        #expect(cut.contains("見積"))
        #expect(cut.count == MeetingSearch.snippetLength + 2)
        #expect(MeetingSearch.excerpt("短い", around: "x") == "短い")
        let head = "見積" + String(repeating: "い", count: 100)
        #expect(MeetingSearch.excerpt(head, around: "見積").hasPrefix("見積"))
        // 見つからなければ頭から
        #expect(MeetingSearch.excerpt(text, around: "無い").hasPrefix("あ"))
    }

    /// 乱択の行と、行の一部を語にした検索で、落ちず・揃え方が 2 回で変わらず・その会議に当たり・切り出しが長すぎない
    @Test func 乱択の文で落ちず行の一部で探せばその会議に当たる() {
        var random = SplitMix(seed: 0x5EA2_C401)
        let pieces = ["ア", "ｱ", "ー", "a", "B", "Ａ", "ｂ", "1", "１", "あ", "漢", " ", "　", "、", "é", "😀", "\u{301}", "\n", "ß", "İ", "㈱"]
        func text(_ max: Int) -> String {
            (0..<Int.random(in: 1...max, using: &random)).map { _ in pieces.randomElement(using: &random) ?? "" }.joined()
        }
        for round in 0..<300 {
            let lines = (0..<Int.random(in: 1...5, using: &random)).map { _ in text(120) }
            let docs = [doc("a", daysAgo: 0, lines: lines), doc("b", daysAgo: 1, lines: [text(40)])]
            let chars = Array(lines[Int.random(in: 0..<lines.count, using: &random)])
            let from = Int.random(in: 0..<chars.count, using: &random)
            let to = Int.random(in: from...min(chars.count - 1, from + 4), using: &random)
            let query = String(chars[from...to])
            #expect(MeetingSearch.normalize(MeetingSearch.normalize(query)) == MeetingSearch.normalize(query), "round \(round)")
            let hits = MeetingSearch.search(MeetingSearchQuery(text: query), in: docs, glossary: Glossary(), now: now)
            for hit in hits {
                #expect(hit.snippets.count <= MeetingSearch.maxSnippets)
                for snippet in hit.snippets { #expect(snippet.text.count <= MeetingSearch.snippetLength + 2, "round \(round)") }
            }
            let tokens = MeetingSearch.tokens(query)
            guard !tokens.isEmpty, tokens.allSatisfy({ token in lines.contains { MeetingSearch.normalize(PromptText.flatten($0)).contains(token) } }) else { continue }
            #expect(hits.contains { $0.meetingID == "a" }, "round \(round): \(query)")
        }
    }
}
