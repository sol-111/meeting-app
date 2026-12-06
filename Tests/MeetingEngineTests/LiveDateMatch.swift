import Foundation
import Testing

enum LiveDateMatch {
    static func folded(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).filter { !$0.isWhitespace }
    }

    static func mentionsDecember(_ text: String, day: Int) -> Bool {
        let t = folded(text)
        let kanji = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "十二", "十三", "十四", "十五"]
        if t.contains("十二月\(kanji[day])日") { return true }
        guard let numeric = try? Regex("(?:^|[^0-9])0?12(?:月|/|-|\\.)0?\(day)(?:[^0-9]|$)") else { return false }
        return t.contains(numeric)
    }
}

@Suite struct LiveDateMatchTests {
    @Test func 十二月五日の書き方の違いを同じ日と読み別の日は読まない() {
        for text in ["12月5日", "12 月 5 日（金）", "１２月５日", "12/5", "12/05(金)", "2026-12-05", "2026年12月5日まで", "十二月五日の金曜"] {
            #expect(LiveDateMatch.mentionsDecember(text, day: 5), "\(text)")
        }
        for text in ["12月15日", "12/15", "11月5日", "112/5", "12/50", "2026-12-25", "金曜まで", ""] {
            #expect(LiveDateMatch.mentionsDecember(text, day: 5) == false, "\(text)")
        }
    }
}
