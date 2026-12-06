import Foundation
@testable import TranscriptDomain
import Testing

@Suite struct EchoGateTests {
    func mic(_ text: String, _ start: Double, _ end: Double) -> Utterance {
        Utterance(speaker: .me, start: start, end: end, text: text)
    }

    func remote(_ text: String, _ start: Double, _ end: Double) -> Utterance {
        Utterance(speaker: SpeakerLabel(channel: .remote, number: nil), start: start, end: end, text: text)
    }

    @Test func 待つ間に届いた相手の発言と比べて回り込みを落とす() {
        var g = EchoGate()
        g.addMic(mic("来週の水曜日までに回答します", 10, 13), now: 13.5)
        do { let r = g.release(now: 14); #expect(r.kept.isEmpty) }
        g.addRemote(remote("はい、来週の水曜日までに回答します", 9.8, 13.2))
        let released = g.release(now: 16.5)
        #expect(released.kept.isEmpty)
        #expect(released.dropped == 1)
        #expect(g.heldCount == 0)
    }

    @Test func 回り込みでない発言は待ったあと出す() {
        var g = EchoGate()
        let mine = mic("こちらで見積もりを作り直します", 20, 22)
        g.addMic(mine, now: 22)
        g.addRemote(remote("ありがとうございます", 22, 23))
        do { let r = g.release(now: 24.9); #expect(r.kept.isEmpty) }
        do { let r = g.release(now: 25); #expect(r.kept == [mine]) }
    }

    @Test func 終わりには待たずに全部出す() {
        var g = EchoGate()
        let mine = mic("以上です", 1, 2)
        g.addMic(mine, now: 2)
        do { let r = g.release(now: 2, flush: true); #expect(r.kept == [mine]) }
    }

    @Test func 古い相手の発言は忘れる() {
        var g = EchoGate()
        g.addRemote(remote("来週の水曜日までに回答します", 0, 3))
        g.addRemote(remote("別の話", 100, 101))
        g.addMic(mic("来週の水曜日までに回答します", 0, 3), now: 101)
        do { let r = g.release(now: 200); #expect(r.kept.count == 1) }
    }
}

@Suite struct FinalTranscriptTests {
    @Test func 特殊トークンを除く() {
        #expect(WhisperText.clean("<|startoftranscript|><|ja|> こんにちは<|0.00|>") == "こんにちは")
        #expect(WhisperText.clean("閉じない <|ja") == "閉じない <|ja")
        #expect(WhisperText.clean("  ふつう ") == "ふつう")
    }

    @Test func 経路ごとに話者を割り当て番号は初めて出た順() throws {
        var ids = (1...10).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0)) ?? UUID() }.makeIterator()
        let tracks = [
            FinalTranscript.Track(channel: .me, texts: [RecognizedText(start: 1, end: 2, text: "自分です")], segments: []),
            FinalTranscript.Track(
                channel: .remote,
                texts: [
                    RecognizedText(start: 5, end: 6, text: "二人目"),
                    RecognizedText(start: 0, end: 1, text: "一人目"),
                    RecognizedText(start: 9, end: 9.5, text: " "),
                    RecognizedText(start: 20, end: 21, text: "遠い"),
                ],
                segments: [
                    SpeakerSegment(speaker: "S7", start: 0, end: 1.5),
                    SpeakerSegment(speaker: "S3", start: 4.5, end: 6),
                ]
            ),
        ]
        let result = FinalTranscript.build(tracks) { ids.next() ?? UUID() }
        #expect(result.map(\.text) == ["一人目", "自分です", "二人目", "遠い"])
        #expect(result.map(\.speaker.displayName) == ["相手 1", "自分", "相手 2", "相手（不明）"])
    }

    @Test func 塊の開始を足して元の時刻に戻し塊の中に収める() {
        let chunk = TimeSpan(start: 10, end: 12)
        let placed = FinalTranscript.place([
            RecognizedText(start: 0.5, end: 1, text: "<|ja|> a", words: [TimeSpan(start: 0.5, end: 0.7), TimeSpan(start: 1.9, end: 2.5)]),
            RecognizedText(start: 1.5, end: 3, text: "b"),
            RecognizedText(start: 1, end: 1.2, text: "<|0.00|>"),
        ], in: chunk)
        #expect(placed == [
            RecognizedText(start: 10.5, end: 11, text: "a", words: [TimeSpan(start: 10.5, end: 10.7), TimeSpan(start: 11.9, end: 12)]),
            RecognizedText(start: 11.5, end: 12, text: "b"),
        ])
    }
}
