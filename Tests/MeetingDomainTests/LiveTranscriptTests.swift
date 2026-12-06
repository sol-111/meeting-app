import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct PartialCutterTests {
    let long = String(repeating: "あ", count: 60) + "、" + String(repeating: "い", count: 60)

    @Test func 確定前の文が黙ったら区切り確定の文からは区切った分を除く() {
        var c = PartialCutter()
        #expect(c.partial("来週の水曜日までに", at: 1) == nil)
        #expect(c.shown == "来週の水曜日までに")
        #expect(c.tick(at: 1.5) == nil)
        #expect(c.tick(at: 1.8) == PartialCut(text: "来週の水曜日までに", start: 1, end: 1.8))
        #expect(c.shown.isEmpty)
        #expect(c.partial("来週の水曜日までに回答", at: 2) == nil)
        #expect(c.shown == "回答")
        let rest = c.final("来週の水曜日までに、回答します。")
        #expect(rest.text == "回答します。")
        #expect(rest.start == 1.8)
        #expect(c == PartialCutter())
    }

    @Test func 短い確定前の文は黙っても区切らない() {
        var c = PartialCutter()
        _ = c.partial("はい", at: 0)
        #expect(c.tick(at: 5) == nil)
        #expect(c.final("はい").text == "はい")
    }

    @Test func 長くなったら句読点で区切り残りを出し続ける() throws {
        var c = PartialCutter()
        let first = c.partial(long, at: 3)
        let cut = try #require(first)
        #expect(cut.text == String(repeating: "あ", count: 60) + "、")
        #expect(c.shown == String(repeating: "い", count: 60))
        #expect(c.final(long + "う").text == String(repeating: "い", count: 60) + "う")
    }

    @Test func 句読点の無い長い文は上限の字数で区切る() throws {
        var c = PartialCutter()
        let first = c.partial(String(repeating: "え", count: 130), at: 0)
        let cut = try #require(first)
        #expect(PartialCutter.weight(cut.text) == PartialCutter.maxCharacters)
        #expect(PartialCutter.weight(c.shown) == 30)
    }

    @Test func 確定で句読点や空白が足されても区切った字数で合わせる() {
        var c = PartialCutter()
        _ = c.partial("それでは始めます 今日は", at: 0)
        _ = c.tick(at: 1)
        #expect(c.final("それでは、始めます。今日は三点です。").text == "三点です。")
    }

    @Test func 乱択で区切っても区切った文と確定の残りをつなぐと確定の文の字になる() {
        var random = SplitMix(seed: 0x4355_5454_4552)
        let pieces = ["あ", "い", "う", "、", "。", " ", "a", "1", "？"]
        for round in 0..<300 {
            let full = (0..<Int.random(in: 1...260, using: &random)).map { _ in pieces.randomElement(using: &random) ?? "あ" }.joined()
            var c = PartialCutter()
            var out: [String] = []
            var now = 0.0
            var end = full.startIndex
            while end < full.endIndex {
                end = full.index(end, offsetBy: min(Int.random(in: 1...30, using: &random), full.distance(from: end, to: full.endIndex)))
                now += Double(Int.random(in: 0...2, using: &random)) * 0.5
                if let cut = c.partial(String(full[..<end]), at: now) { out.append(cut.text) }
                if Bool.random(using: &random), let cut = c.tick(at: now + 1) {
                    out.append(cut.text)
                    now += 1
                }
            }
            out.append(c.final(full).text)
            let significant = { (s: String) in String(s.filter(PartialCutter.isSignificant)) }
            #expect(significant(out.joined()) == significant(full), "round \(round): \(full)")
            #expect(out.dropLast().allSatisfy { PartialCutter.weight($0) <= PartialCutter.maxCharacters }, "round \(round)")
        }
    }
}
