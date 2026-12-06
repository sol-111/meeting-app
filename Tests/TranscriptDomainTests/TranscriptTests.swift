import Foundation
import TranscriptDomain
import Testing

@Suite struct TranscriptTests {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()

    @Test func 話者の呼び名は経路ごとの番号で自分だけ番号を持たない() {
        #expect(SpeakerLabel.me.displayName == "自分")
        #expect(SpeakerLabel(channel: .me, number: 3) == .me)
        #expect(SpeakerLabel(channel: .remote, number: 1).displayName == "相手 1")
        #expect(SpeakerLabel(channel: .room, number: 2).displayName == "部屋 2")
        #expect(SpeakerLabel(channel: .inPerson, number: 3).displayName == "話者 3")
        #expect(SpeakerLabel(channel: .remote, number: nil).displayName == "相手（不明）")
    }

    @Test func 会議中は番号を振らないので番号の無い経路を経路だけで呼ぶ() {
        #expect(SpeakerLabel(channel: .remote, number: nil).name(.live) == "相手")
        #expect(SpeakerLabel(channel: .room, number: nil).name(.live) == "部屋")
        #expect(SpeakerLabel(channel: .inPerson, number: nil).name(.live) == "話者")
        #expect(SpeakerLabel.me.name(.live) == "自分")
        #expect(SpeakerLabel(channel: .remote, number: 2).name(.live) == "相手 2")
        #expect(SpeakerLabel(channel: .remote, number: nil).name(.final) == "相手（不明）")
    }

    @Test func 経路の違う同じ番号は別の話者() {
        #expect(SpeakerLabel(channel: .remote, number: 1) != SpeakerLabel(channel: .room, number: 1))
        #expect(Set([SpeakerLabel(channel: .remote, number: 1), SpeakerLabel(channel: .room, number: 1)]).count == 2)
    }

    @Test func 経路の性質() {
        #expect(Channel.allCases.filter(\.isMicrophone) == [.me, .room, .inPerson])
        #expect(Channel.allCases.filter(\.isNumbered) == [.remote, .room, .inPerson])
    }

    @Test func 場面ごとにマイク側の経路と相手の音を取るかが決まる() {
        #expect(MeetingScene.web.microphoneChannel == .me)
        #expect(MeetingScene.roomToWeb.microphoneChannel == .room)
        #expect(MeetingScene.inPerson.microphoneChannel == .inPerson)
        #expect(MeetingScene.allCases.filter(\.capturesRemote) == [.web, .roomToWeb])
    }

    @Test func 発言は1行のJSONに書いて読み戻せる() throws {
        let u = Utterance(id: id, speaker: SpeakerLabel(channel: .remote, number: 2), start: 1.5, end: 3, text: "a/b です")
        let line = try TranscriptLog.line(u)
        #expect(line == #"{"channel":"remote","end":3,"id":"00000000-0000-0000-0000-000000000001","speaker":2,"start":1.5,"text":"a/b です"}"#)
        #expect(line.contains("\n") == false)
        #expect(try TranscriptLog.parse(line + "\n") == [u])
        #expect(u.channel == .remote)
    }

    @Test func 自分の発言は番号を書かない() throws {
        let u = Utterance(id: id, speaker: .me, start: 0, end: 1, text: "はい")
        let line = try TranscriptLog.line(u)
        #expect(line.contains("speaker") == false)
        #expect(try TranscriptLog.parse(line) == [u])
    }

    @Test func 空行は飛ばし読めない行は行番号つきで止める() throws {
        let a = try TranscriptLog.line(Utterance(id: id, speaker: .me, start: 0, end: 1, text: "x"))
        #expect(try TranscriptLog.parse("\n\(a)\n  \n\(a)").count == 2)
        #expect(throws: TranscriptLog.Failure.unreadableLine(3)) { try TranscriptLog.parse("\(a)\n\n{\"broken\n") }
    }

    @Test(arguments: [
        #"{"channel":"me","speaker":1,"start":0,"end":1,"id":"00000000-0000-0000-0000-000000000001","text":"x"}"#,
        #"{"channel":"remote","speaker":0,"start":0,"end":1,"id":"00000000-0000-0000-0000-000000000001","text":"x"}"#,
        #"{"channel":"remote","start":2,"end":1,"id":"00000000-0000-0000-0000-000000000001","text":"x"}"#,
        #"{"channel":"remote","start":-1,"end":1,"id":"00000000-0000-0000-0000-000000000001","text":"x"}"#,
        #"{"channel":"phone","start":0,"end":1,"id":"00000000-0000-0000-0000-000000000001","text":"x"}"#,
    ])
    func 形の合わない行は読まない(line: String) {
        #expect(throws: TranscriptLog.Failure.unreadableLine(1)) { try TranscriptLog.parse(line) }
    }

    @Test func 形の合わない理由を分けて返す() {
        let decoder = JSONDecoder()
        func decode(_ s: String) throws { _ = try decoder.decode(Utterance.self, from: Data(s.utf8)) }
        let tail = #","id":"00000000-0000-0000-0000-000000000001","text":"x"}"#
        #expect(throws: Utterance.Failure.numberedMe) { try decode(#"{"channel":"me","speaker":1,"start":0,"end":1"# + tail) }
        #expect(throws: Utterance.Failure.badSpeakerNumber(0)) { try decode(#"{"channel":"room","speaker":0,"start":0,"end":1"# + tail) }
        #expect(throws: Utterance.Failure.badTime) { try decode(#"{"channel":"room","start":3,"end":1"# + tail) }
    }

    @Test func 議事録用の本文は時刻の順に話者と本文を並べる() {
        let later = Utterance(speaker: SpeakerLabel(channel: .remote, number: 1), start: 5, end: 6, text: "後")
        let first = Utterance(speaker: .me, start: 1, end: 2, text: "先")
        let same = Utterance(speaker: SpeakerLabel(channel: .remote, number: 2), start: 5, end: 7, text: "同時")
        #expect(TranscriptLog.minutesText([later, first, same], naming: .final) == "自分: 先\n相手 1: 後\n相手 2: 同時")
        #expect(TranscriptLog.minutesText([], naming: .final) == "")
        let unnumbered = Utterance(speaker: SpeakerLabel(channel: .remote, number: nil), start: 3, end: 4, text: "中")
        #expect(TranscriptLog.minutesText([first, unnumbered], naming: .live) == "自分: 先\n相手: 中")
        #expect(TranscriptLog.minutesText([first, unnumbered], naming: .final) == "自分: 先\n相手（不明）: 中")
    }
}

@Suite struct FinalTranscriptEchoTests {
    @Test func 確定版のマイク側から回り込みを落とし相手が無ければそのまま() {
        let echo = "来週の水曜日までに回答します"
        let remote = Utterance(speaker: SpeakerLabel(channel: .remote, number: 1), start: 0, end: 2, text: echo)
        let mine = Utterance(speaker: .me, start: 0.1, end: 2, text: echo)
        let reply = Utterance(speaker: .me, start: 3, end: 4, text: "承知しました。確認して連絡します")
        #expect(FinalTranscript.removingEcho([remote, mine, reply]) == [remote, reply])
        #expect(FinalTranscript.removingEcho([mine, reply]) == [mine, reply])
    }
}
