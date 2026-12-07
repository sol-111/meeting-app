import Foundation
import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct SelfProfileDomainTests {
    @Test func 前の版の設定は自分の名前なしで読める() throws {
        let old = Data(#"{"language":"japanese","translate":true}"#.utf8)
        let preferences = try MeetingPreferences.decode(old)
        #expect(preferences.selfName == nil)
        #expect(preferences.translate)
        let named = try MeetingPreferences.decode(Data(#"{"selfName":"  清野 "}"#.utf8))
        #expect(named.selfName == "清野")
        let blank = try MeetingPreferences.decode(Data(#"{"selfName":"   ","selfNames":"a,b"}"#.utf8))
        #expect(blank.selfName == nil)
        let wrongType = try MeetingPreferences.decode(Data(#"{"selfName":12}"#.utf8))
        #expect(wrongType.selfName == nil)
        let round = try MeetingPreferences.decode(MeetingPreferences.encode(MeetingPreferences(selfName: "清野")))
        #expect(round.selfName == "清野")
    }

    @Test func Askに渡す行は自分を設定の名前で出す() {
        let me = Utterance(speaker: .me, start: 1, end: 2, text: "はい")
        let other = Utterance(speaker: SpeakerLabel(channel: .inPerson, number: 2), start: 3, end: 4, text: "そうです")
        let lines = LineNumbering.inOrder([me, other])
        var names = SpeakerNames([.me: "前の名前", SpeakerLabel(channel: .inPerson, number: 2): "自分"])
        #expect(LineNumbering.line(lines[0], naming: .final, names: names).contains("] 自分: はい"))
        #expect(LineNumbering.line(lines[1], naming: .final, names: names).contains("] 話者 2（自分）: そうです"))
        names.selfName = "清野"
        #expect(LineNumbering.line(lines[0], naming: .final, names: names).contains("] 自分（清野）: はい"))
        #expect(LineNumbering.line(lines[1], naming: .final, names: names).contains("] 話者 2（清野）: そうです"))
    }

    @Test func Askには利用者本人がどの話者かを伝える() {
        let prompt = ChatPrompt.meeting(
            question: "決定事項", transcript: "[#1 00:00:01] 自分（清野）: はい", history: [],
            startedAt: Date(timeIntervalSince1970: 0), endedAt: nil, tags: [], selfName: "清野"
        )
        #expect(prompt.contains("利用者（この会議を録音した本人）は「清野」"))
    }
}
