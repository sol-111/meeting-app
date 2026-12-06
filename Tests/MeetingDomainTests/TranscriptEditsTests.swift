import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

private let remote1 = SpeakerLabel(channel: .remote, number: 1)
private let remote2 = SpeakerLabel(channel: .remote, number: 2)
private let remote3 = SpeakerLabel(channel: .remote, number: 3)

@Suite struct TranscriptEditsTests {
    let lines = [
        Utterance(id: uid(1), speaker: .me, start: 0, end: 4, text: "始めます"),
        Utterance(id: uid(2), speaker: remote1, start: 5, end: 9, text: "見積もりお出しします"),
        Utterance(id: uid(3), speaker: remote3, start: 10, end: 14, text: "来週までに"),
        Utterance(id: uid(4), speaker: remote3, start: 15, end: 18, text: "確認します"),
    ]

    @Test func 文と話者を直すと行の数と順と時刻は変わらない() throws {
        var edits = TranscriptEdits()
        try edits.setText("見積もりを出します", of: lines[1], original: lines[1])
        try edits.setSpeaker(remote2, of: lines[2], original: lines[2])
        let applied = edits.apply(lines)
        #expect(applied.utterances.map(\.id) == lines.map(\.id))
        #expect(applied.utterances.map(\.start) == lines.map(\.start))
        #expect(applied.utterances[1].text == "見積もりを出します")
        #expect(applied.utterances[2].speaker == remote2)
        #expect(applied.edited == [uid(2), uid(3)])
        #expect(applied.unanchored == 0)
    }

    @Test func 元に戻す直しは消え空の文と別の経路は断る() throws {
        var edits = TranscriptEdits()
        try edits.setText("直した", of: lines[1], original: lines[1])
        let shown = edits.apply(lines).utterances
        try edits.setText(lines[1].text, of: shown[1], original: lines[1])
        #expect(edits.lines.isEmpty)
        #expect(throws: TranscriptEdits.Rejection.emptyText) { try edits.setText("  \n", of: lines[1], original: lines[1]) }
        #expect(throws: TranscriptEdits.Rejection.tooLong) {
            try edits.setText(String(repeating: "あ", count: TranscriptEdits.maxTextLength + 1), of: lines[1], original: lines[1])
        }
        #expect(throws: TranscriptEdits.Rejection.otherChannel) { try edits.setSpeaker(.me, of: lines[1], original: lines[1]) }
        try edits.setSpeaker(remote2, of: lines[1], original: lines[1])
        try edits.setText("直した", of: lines[1], original: lines[1])
        edits.revert(lines[1])
        #expect(edits.lines.isEmpty)
    }

    @Test func まとめるとその話者の行を一行ずつ付け替える() throws {
        var edits = TranscriptEdits()
        try edits.merge(remote3, into: remote1, lines: lines, originals: lines)
        let applied = edits.apply(lines)
        #expect(applied.utterances.filter { $0.speaker == remote1 }.map(\.id) == [uid(2), uid(3), uid(4)])
        #expect(edits.lines.count == 2)
        #expect(throws: TranscriptEdits.Rejection.sameSpeaker) { try edits.merge(remote1, into: remote1, lines: lines, originals: lines) }
        #expect(throws: TranscriptEdits.Rejection.otherChannel) { try edits.merge(remote1, into: .me, lines: lines, originals: lines) }
        try edits.merge(remote1, into: remote3, lines: applied.utterances, originals: lines)
        #expect(edits.apply(lines).utterances.filter { $0.speaker == remote3 }.map(\.id) == [uid(2), uid(3), uid(4)])
        #expect(edits.lines.count == 1)
    }

    @Test func 二のやり直しで行が替わっても時刻の重なる行に当たり当たらない直しは数える() throws {
        var edits = TranscriptEdits()
        try edits.setText("見積もりを出します", of: lines[1], original: lines[1])
        try edits.setSpeaker(remote2, of: lines[3], original: lines[3])
        let redone = [
            Utterance(id: uid(11), speaker: .me, start: 0.2, end: 4.1, text: "始めます"),
            Utterance(id: uid(12), speaker: SpeakerLabel(channel: .remote, number: 2), start: 5.3, end: 9.4, text: "見積もり出します"),
            Utterance(id: uid(13), speaker: SpeakerLabel(channel: .remote, number: 1), start: 10, end: 14, text: "来週までに"),
        ]
        let applied = edits.apply(redone)
        #expect(applied.utterances[1].text == "見積もりを出します")
        #expect(applied.edited == [uid(12)])
        #expect(applied.unanchored == 1)
        #expect(edits.lines.count == 2)
    }

    @Test func 重なりが半分に届かない行と別の経路の行には当てない() {
        let edit = TranscriptLineEdit(anchor: lines[1], text: "x")
        let shifted = [Utterance(id: uid(20), speaker: remote1, start: 7.5, end: 12, text: "a")]
        #expect(TranscriptEdits.anchor(edit, in: shifted) == nil)
        let mine = [Utterance(id: uid(21), speaker: .me, start: 5, end: 9, text: "a")]
        #expect(TranscriptEdits.anchor(edit, in: mine) == nil)
        let two = [
            Utterance(id: uid(22), speaker: remote1, start: 4, end: 8, text: "a"),
            Utterance(id: uid(23), speaker: remote1, start: 5, end: 9.5, text: "b"),
        ]
        #expect(TranscriptEdits.anchor(edit, in: two) == 1)
    }

    @Test func 変更を行の番号でなくidで受け時刻を残し無い行と断りを返す() throws {
        var edits = TranscriptEdits()
        let now = Date(timeIntervalSince1970: 100)
        try edits.apply(.text(uid(2), "見積もりを出します"), to: lines, at: now)
        try edits.apply(.speaker(uid(3), remote2), to: lines, at: now)
        try edits.apply(.merge(from: remote3, into: remote1), to: lines, at: now)
        #expect(edits.updatedAt == now)
        #expect(edits.apply(lines).utterances.map(\.speaker) == [.me, remote1, remote2, remote1])
        try edits.apply(.revert(uid(2)), to: lines, at: now)
        #expect(edits.apply(lines).utterances[1].text == lines[1].text)
        #expect(throws: TranscriptEditRefusal.notFound) { try edits.apply(.text(uid(99), "x"), to: lines, at: now) }
        #expect(throws: TranscriptEditRefusal.rejected(.emptyText)) { try edits.apply(.text(uid(2), " "), to: lines, at: now) }
        #expect(throws: TranscriptEditRefusal.rejected(.sameSpeaker)) { try edits.apply(.merge(from: remote1, into: remote1), to: lines, at: now) }
    }

    @Test func 書いて読むと同じになる() throws {
        var edits = TranscriptEdits()
        try edits.setText("直した", of: lines[1], original: lines[1])
        try edits.setSpeaker(remote2, of: lines[2], original: lines[2])
        #expect(try TranscriptEdits.decode(try JSONEncoder().encode(edits)) == edits)
        #expect(throws: (any Error).self) { try TranscriptEdits.decode(Data("{".utf8)) }
    }

    @Test func 乱択の直しでも行の数と順と時刻は変わらない() throws {
        var random = SplitMix(seed: 20261204)
        for _ in 0 ..< 200 {
            var edits = TranscriptEdits()
            for _ in 0 ..< Int(random.next() % 6) {
                let line = lines[Int(random.next() % UInt64(lines.count))]
                switch random.next() % 3 {
                case 0: try? edits.setText("直\(random.next() % 10)", of: line, original: line)
                case 1: try? edits.setSpeaker([remote1, remote2, remote3][Int(random.next() % 3)], of: line, original: line)
                default: edits.revert(line)
                }
            }
            let applied = edits.apply(lines)
            #expect(applied.utterances.map(\.id) == lines.map(\.id))
            #expect(applied.utterances.map(\.channel) == lines.map(\.channel))
            #expect(applied.unanchored == 0)
            #expect(edits.lines.allSatisfy { !$0.isEmpty })
        }
    }
}
