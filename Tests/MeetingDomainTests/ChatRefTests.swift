import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

@Suite struct ChatRefTests {
    let at = Date(timeIntervalSince1970: 1_800_000_000)

    func lines(_ starts: [TimeInterval]) -> [NumberedLine] {
        LineNumbering.numbered(starts.enumerated().map { Utterance(id: uid($0.offset), speaker: .me, start: $0.element, end: $0.element + 1, text: "\($0.offset)") })
    }

    @Test func 番号の振り方が同じならそのまま違えば時刻の近い行に直す() {
        let live = lines([10, 20, 30])
        let basis = ChatBasis(source: .live)
        let ref = ChatRef(line: 2).anchored(lines: live, basis: basis)
        #expect(ref.start == 20)
        #expect(ref.basis == basis)
        #expect(ref.line(in: live, basis: basis) == 2)
        // ② で行が増えて番号がずれた
        let final = lines([5, 10, 18, 25, 30])
        let finalBasis = ChatBasis(source: .final)
        #expect(ref.line(in: final, basis: finalBasis) == 3)
        // 時刻が無い根拠は、振り方が変わると開けない。振り方の分からない前の記録はそのまま
        #expect(ChatRef(line: 2, basis: basis).line(in: final, basis: finalBasis) == nil)
        #expect(ChatRef(line: 2).line(in: final, basis: finalBasis) == 2)
        #expect(ChatRef(line: 9).line(in: final, basis: finalBasis) == nil)
        #expect(ChatRef(line: nil, basis: basis).line(in: final, basis: finalBasis) == nil)
    }

    @Test func 前の版の議事録の時刻つきの振り方は時刻を1秒まで同じとみなす() {
        let a = ChatBasis(source: .final, minutesCreatedAt: at)
        #expect(a.matches(ChatBasis(source: .final, minutesCreatedAt: at.addingTimeInterval(0.4))))
        #expect(a.matches(ChatBasis(source: .final, minutesCreatedAt: at.addingTimeInterval(60))) == false)
        #expect(a.matches(ChatBasis(source: .final)) == false)
        #expect(a.matches(ChatBasis(source: .live, minutesCreatedAt: at)) == false)
        let data = MeetingDetailData(meetingID: "m", lines: [], naming: .final)
        #expect(data.chatBasis == ChatBasis(source: .final))
        #expect(MeetingDetailData(meetingID: "m", lines: [], naming: .live).chatBasis == ChatBasis(source: .live))
    }

    @Test func 前の形の履歴も読み時刻と振り方を残す() throws {
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","askedAt":"2026-11-30T01:00:00Z","question":"q","answer":"a","refs":[{"line":3}],"costUSD":0.1}"#
        let (turns, dropped) = ChatLog.parse(old)
        #expect(dropped == 0)
        #expect(turns.first?.refs == [ChatRef(line: 3)])
        let turn = ChatTurn(
            id: uid(2), askedAt: Date(timeIntervalSince1970: 1_800_000_000), question: "q", answer: "a",
            refs: [ChatRef(meetingID: "m", line: 4, start: 12.5, basis: ChatBasis(source: .final, minutesCreatedAt: Date(timeIntervalSince1970: 1_799_999_000)))]
        )
        #expect(ChatLog.parse(try ChatLog.line(turn)).turns == [turn])
    }

    @Test func 読んだ履歴と届いた答えは重ねず時刻の順に合わせる() {
        func turn(_ n: Int, _ t: TimeInterval) -> ChatTurn {
            ChatTurn(id: uid(n), askedAt: Date(timeIntervalSince1970: t), question: "\(n)", answer: "a")
        }
        // 読む前に答えが届いた（読んだ履歴にも入っている）
        #expect(ChatLog.merged([turn(3, 30)], [turn(1, 10), turn(3, 30)]).map(\.id) == [uid(1), uid(3)])
        // 読んだ履歴に入っていない答え（読んだあとに書いた）は落とさない
        #expect(ChatLog.merged([turn(3, 30)], [turn(1, 10)]).map(\.id) == [uid(1), uid(3)])
        #expect(ChatLog.merged([turn(1, 10)], [turn(2, 20)]).map(\.id) == [uid(1), uid(2)])
        #expect(ChatLog.merged([], []).isEmpty)
    }

    @Test func 答えの形が崩れても答えは使う() throws {
        #expect(try ChatReply.meeting(#"{"answer":"a","refs":3}"#, lineCount: 5).refs == [ChatRef(line: 3)])
        #expect(try ChatReply.meeting(#"{"answer":"a","refs":{"x":1}}"#, lineCount: 5).refs.isEmpty)
        #expect(try ChatReply.meeting(##"{"answer":"a","refs":"#2, #4"}"##, lineCount: 5).refs == [ChatRef(line: 2), ChatRef(line: 4)])
    }

    /// 乱択で根拠の欄を壊しても、答えが文字列なら答えは読める
    @Test func 乱択で根拠を壊しても答えは残る() throws {
        var random = SplitMix(seed: 0x4348_4154_52)
        let refs = ["null", "1", "\"#2\"", "{}", "[null,{\"x\":1},\"#3\",4]", "\"x\"", "[[1]]", "true", "[1.5]"]
        for round in 0..<300 {
            let answer = "答え\(round)"
            let text = "{\"answer\":\"\(answer)\",\"refs\":\(refs.randomElement(using: &random) ?? "null")}"
            #expect(try ChatReply.meeting(text, lineCount: Int.random(in: 0...5, using: &random)).answer == answer, "round \(round): \(text)")
        }
    }
}
