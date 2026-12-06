import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@Suite struct TranscriptLayoutTests {
    static let a = SpeakerLabel(channel: .remote, number: 1)
    static let b = SpeakerLabel(channel: .remote, number: 2)

    static func lines(_ items: [(SpeakerLabel, Double, Double, String)]) -> [NumberedLine] {
        items.enumerated().map { index, item in
            NumberedLine(number: index + 1, utterance: Utterance(id: UUID(index), speaker: item.0, start: item.1, end: item.2, text: item.3))
        }
    }

    @Test func 話者の割合は話した長さで多い順に出し同じなら先に話した順() {
        let lines = Self.lines([
            (.me, 0, 10, "はい"), (Self.a, 10, 40, "長く話す"), (Self.b, 40, 50, "少し"), (.me, 50, 60, "また"),
        ])
        let shares = TranscriptLayout.shares(lines)
        #expect(shares.map(\.speaker) == [Self.a, .me, Self.b])
        #expect(shares.map(\.percent) == [50, 33, 17])
        #expect(shares.map(\.lines) == [1, 2, 1])
        // 同じ長さなら先に話した人が先
        let tie = TranscriptLayout.shares(Self.lines([(Self.b, 0, 5, "x"), (Self.a, 5, 10, "y")]))
        #expect(tie.map(\.speaker) == [Self.b, Self.a])
        #expect(TranscriptLayout.shares([]).isEmpty)
    }

    @Test func 長さが取れない行は字数で数える() {
        let lines = Self.lines([(.me, 3, 3, "ああああああ"), (Self.a, 5, 4, "いいいいいいいいいいいい")])
        #expect(TranscriptLayout.shares(lines).map(\.percent) == [67, 33])
    }

    @Test func 同じ人の続けての発言をまとめ間が空く_人が替わる_上限で分ける() {
        let lines = Self.lines([
            (.me, 0, 5, "1"), (.me, 6, 10, "2"), (Self.a, 11, 15, "3"), (Self.a, 100, 105, "4"), (Self.a, 106, 110, "5"),
        ])
        let groups = TranscriptLayout.groups(lines)
        #expect(groups.map { $0.lines.map(\.number) } == [[1, 2], [3], [4, 5]])
        #expect(groups.map(\.id) == [1, 3, 4])
        #expect(groups.map(\.speaker) == [.me, Self.a, Self.a])
        let many = Self.lines((0..<8).map { (.me, Double($0), Double($0) + 0.5, "\($0)") })
        #expect(TranscriptLayout.groups(many, limit: 3).map(\.lines.count) == [3, 3, 2])
        #expect(TranscriptLayout.numberRange(groups[0]) == "#1–2")
        #expect(TranscriptLayout.numberRange(groups[1]) == "#3")
        #expect(TranscriptLayout.groupID(of: 2, in: groups) == 1)
        #expect(TranscriptLayout.groupID(of: 5, in: groups) == 4)
        #expect(TranscriptLayout.groupID(of: 9, in: groups) == nil)
    }

    @Test func 話者で絞ると離れた発言はまとめない() {
        let lines = Self.lines([(.me, 0, 1, "1"), (Self.a, 1, 2, "2"), (.me, 2, 3, "3")])
        let mine = TranscriptLayout.filtered(lines, speaker: .me)
        #expect(mine.map(\.number) == [1, 3])
        #expect(TranscriptLayout.groups(mine).count == 2)
        #expect(TranscriptLayout.filtered(lines, speaker: nil) == lines)
    }

    @Test func 検索の当たりと前後の移動と件数の字() {
        let lines = Self.lines([(.me, 0, 1, "テストです"), (Self.a, 1, 2, "別の話"), (.me, 2, 3, "テスト環境の テスト")])
        let hits = TranscriptLayout.hits(lines, query: "テスト")
        #expect(hits == [1, 3])
        #expect(TranscriptLayout.hits(lines, query: "  ").isEmpty)
        #expect(TranscriptLayout.step(nil, count: 2, forward: true) == 0)
        #expect(TranscriptLayout.step(nil, count: 2, forward: false) == 1)
        #expect(TranscriptLayout.step(0, count: 2, forward: true) == 1)
        #expect(TranscriptLayout.step(1, count: 2, forward: true) == 0)
        #expect(TranscriptLayout.step(0, count: 2, forward: false) == 1)
        #expect(TranscriptLayout.step(5, count: 2, forward: true) == 0)
        #expect(TranscriptLayout.step(0, count: 0, forward: true) == nil)
        #expect(TranscriptLayout.position(1, count: 3) == "2 / 3")
        #expect(TranscriptLayout.position(nil, count: 3) == "0 / 3")
        #expect(TranscriptLayout.position(nil, count: 0) == "0件")
    }
}
