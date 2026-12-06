import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct GlossaryCandidatesTests {
    static func lines(_ texts: [String]) -> [NumberedLine] {
        texts.enumerated().map { offset, text in
            NumberedLine(number: offset + 1, utterance: Utterance(id: UUID(), speaker: .me, start: Double(offset), end: Double(offset) + 1, text: text))
        }
    }

    let lines = Self.lines(["クロードコードを入れました", "ソランサスの件です", "クロードコードは便利", "今日は晴れ"])

    @Test func 答えを読み行を文字起こしから探して最初の行を添える() throws {
        let reply = #"前置き {"items":[{"wrong":" クロードコード ","correct":"Claude Code"},{"wrong":"ソランサス","correct":"Solanthus"}]}"#
        let items = try GlossaryCandidates.parse(reply, lines: lines, known: [], ignored: [])
        #expect(items == [
            GlossaryCandidate(wrong: "クロードコード", correct: "Claude Code", lines: [1, 3], context: "クロードコードを入れました"),
            GlossaryCandidate(wrong: "ソランサス", correct: "Solanthus", lines: [2], context: "ソランサスの件です"),
        ])
    }

    @Test func 作られた語_同じ語_正しい表記と同じ語_形の崩れた要素は落とす() throws {
        let reply = #"""
        {"items":[
          {"wrong":"存在しない語","correct":"X"},
          {"wrong":"ソランサス","correct":"Solanthus"},
          {"wrong":"ソランサス","correct":"ソランサス社"},
          {"wrong":"今日","correct":"今日"},
          {"wrong":3},
          "文字",
          {"correct":"Y"}
        ]}
        """#
        let items = try GlossaryCandidates.parse(reply, lines: lines, known: [], ignored: [])
        #expect(items.map(\.wrong) == ["ソランサス"])
        #expect(items.first?.correct == "Solanthus")
    }

    @Test func 辞書にある語と今後出さない語は外す() throws {
        let reply = #"{"items":[{"wrong":"クロードコード","correct":"Claude Code"},{"wrong":"ソランサス","correct":"Solanthus"},{"wrong":"晴れ","correct":"ハレ"}]}"#
        let known = [GlossaryEntry(term: "晴れ"), GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])]
        let items = try GlossaryCandidates.parse(reply, lines: lines, known: known, ignored: ["クロードコード"])
        #expect(items.isEmpty)
        // 開き直したときも同じように外す
        let cached = [GlossaryCandidate(wrong: "ソランサス", correct: "Solanthus"), GlossaryCandidate(wrong: "ほかの語", correct: "ホカ")]
        #expect(GlossaryCandidates.filtered(cached, known: known, ignored: []).map(\.wrong) == ["ほかの語"])
    }

    @Test func 読めない答えは投げ_空の並びは空() throws {
        #expect(throws: AdvisorReply.Failure.unreadable) { try GlossaryCandidates.parse("ごめんなさい", lines: lines, known: [], ignored: []) }
        #expect(try GlossaryCandidates.parse(#"{"items":[]}"#, lines: lines, known: [], ignored: []).isEmpty)
    }

    @Test func 多くても30個() throws {
        let many = Self.lines((1...40).map { "語\($0)番" })
        let items = (1...40).map { #"{"wrong":"語\#($0)番","correct":"ご\#($0)"}"# }.joined(separator: ",")
        #expect(try GlossaryCandidates.parse(#"{"items":[\#(items)]}"#, lines: many, known: [], ignored: []).count == GlossaryCandidates.maxItems)
    }

    @Test func 取り込むと同じ正しい表記の語へ誤りの形を足し重ねない() {
        let glossary = Glossary(global: [GlossaryEntry(term: "Claude Code", variants: ["クロード"])], tags: ["acme": [GlossaryEntry(term: "既存")]])
        let picks = [
            GlossaryPick(wrong: "クロードコード", correct: "Claude Code"),
            GlossaryPick(wrong: "クロード", correct: "Claude Code"),
            GlossaryPick(wrong: "ソランサス", correct: " Solanthus "),
            GlossaryPick(wrong: "同じ", correct: "同じ"),
        ]
        let global = GlossaryCandidates.importing(picks, into: glossary, scope: .global)
        #expect(global.global == [
            GlossaryEntry(term: "Claude Code", variants: ["クロード", "クロードコード"]),
            GlossaryEntry(term: "Solanthus", variants: ["ソランサス"]),
        ])
        #expect(global.tags == glossary.tags)

        let tagged = GlossaryCandidates.importing([GlossaryPick(wrong: "ソランサス", correct: "Solanthus")], into: glossary, scope: .tag("acme"))
        #expect(tagged.tags["acme"] == [GlossaryEntry(term: "既存"), GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])])
        #expect(tagged.global == glossary.global)
    }

    @Test func 残した結果を読み書きし_読めなければnil() throws {
        let set = GlossaryCandidateSet(createdAt: Date(timeIntervalSince1970: 1_794_456_306), items: [GlossaryCandidate(wrong: "a", correct: "b", lines: [1], context: "a です")], costUSD: 0.02)
        #expect(GlossaryCandidates.decode(try GlossaryCandidates.encode(set)) == set)
        #expect(GlossaryCandidates.decode(Data("壊れた".utf8)) == nil)
    }

    @Test func 今後出さない語は寛く読む() throws {
        #expect(GlossaryIgnoreList.decode(Data(#"{"words":["a", 3, " b ", "a", "", null]}"#.utf8)) == ["a", "b"])
        #expect(GlossaryIgnoreList.decode(Data("[]".utf8)) == [])
        #expect(GlossaryIgnoreList.decode(Data("x".utf8)) == [])
        let words = GlossaryIgnoreList.adding("c", to: GlossaryIgnoreList.adding(" a ", to: ["a"]))
        #expect(words == ["a", "c"])
        #expect(GlossaryIgnoreList.decode(try GlossaryIgnoreList.encode(words)) == words)
    }

    @Test func 指示に文字起こしと名前と辞書の語を入れる() {
        let prompt = GlossaryCandidates.prompt(transcript: "[#1 00:00:00] 自分: こんにちは", tags: ["acme"], speakers: ["清水"], known: ["Claude Code"])
        #expect(prompt.contains("<transcript>\n[#1 00:00:00] 自分: こんにちは\n</transcript>"))
        #expect(prompt.contains("タグ: acme"))
        #expect(prompt.contains("話者の名前: 清水"))
        #expect(prompt.contains("Claude Code"))
        #expect(prompt.contains("多くても 30 個"))
    }
}
