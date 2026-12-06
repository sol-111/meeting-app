import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

private struct IDs {
    private var next = 0
    mutating func make() -> UUID {
        defer { next += 1 }
        return uid(next)
    }
}

private let remote1 = SpeakerLabel(channel: .remote, number: 1)

private func utterances() -> [Utterance] {
    [
        Utterance(id: uid(900), speaker: remote1, start: 221.4, end: 225, text: "来週までに見積もりを\n出します"),
        Utterance(id: uid(901), speaker: .me, start: 3, end: 4, text: "始めます"),
        Utterance(id: uid(902), speaker: .me, start: 3, end: 5, text: "よろしくお願いします"),
    ]
}

@Suite struct LineNumberingTests {
    @Test func 時刻の順に1から番号を振り同じ時刻は記録の順() {
        let lines = LineNumbering.numbered(utterances())
        #expect(lines.map(\.number) == [1, 2, 3])
        #expect(lines.map(\.utterance.text) == ["始めます", "よろしくお願いします", "来週までに見積もりを\n出します"])
    }

    @Test func 行は番号と時刻と話者と名前と本文で改行は空白にする() {
        let lines = LineNumbering.numbered(utterances())
        let names = SpeakerNames([remote1: "山田"])
        #expect(LineNumbering.line(lines[2], naming: .final, names: names) == "[#3 00:03:41] 相手 1（山田）: 来週までに見積もりを 出します")
        #expect(LineNumbering.line(lines[0], naming: .final, names: names) == "[#1 00:00:03] 自分: 始めます")
        #expect(LineNumbering.render(lines, naming: .live, names: SpeakerNames()).split(separator: "\n").count == 3)
    }

    @Test func 時刻は時分秒で負や数でない値は0() {
        #expect(LineNumbering.clock(3_725.9) == "01:02:05")
        #expect(LineNumbering.clock(-5) == "00:00:00")
        #expect(LineNumbering.clock(.nan) == "00:00:00")
    }
}
