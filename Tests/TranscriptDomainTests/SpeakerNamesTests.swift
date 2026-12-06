import Foundation
@testable import TranscriptDomain
import Testing

@Suite struct SpeakerNamesTests {
    let remote1 = SpeakerLabel(channel: .remote, number: 1)
    let remote2 = SpeakerLabel(channel: .remote, number: 2)
    let remoteUnknown = SpeakerLabel(channel: .remote, number: nil)

    @Test func 名前を付けられるのは自分と番号の付いた話者() {
        #expect(SpeakerNames.isNameable(.me))
        #expect(SpeakerNames.isNameable(remote1))
        #expect(SpeakerNames.isNameable(remoteUnknown) == false)
        var names = SpeakerNames()
        names.set(remoteUnknown, "誰か")
        #expect(names.isEmpty)
        #expect(SpeakerNames([remoteUnknown: "誰か"]).isEmpty)
    }

    @Test func 名前を整え空なら外す() {
        var names = SpeakerNames()
        names.set(remote1, "  山田 ")
        #expect(names.name(for: remote1, .final) == "山田")
        names.set(remote1, " ")
        #expect(names.name(for: remote1, .final) == "相手 1")
        names.set(remote1, "a\nb")
        #expect(names.isEmpty)
        #expect(SpeakerNames.normalize(String(repeating: "あ", count: SpeakerNames.maxLength + 1)) == nil)
    }

    @Test func 話者ごとの発言は初めて話した順に数を限って出す() {
        let utterances = [
            Utterance(speaker: remote2, start: 5, end: 6, text: "c"),
            Utterance(speaker: remote1, start: 1, end: 2, text: "a"),
            Utterance(speaker: remoteUnknown, start: 0, end: 1, text: "不明"),
            Utterance(speaker: remote1, start: 3, end: 4, text: "b"),
            Utterance(speaker: .me, start: 4, end: 5, text: "me"),
            Utterance(speaker: remote1, start: 7, end: 8, text: "d"),
        ]
        let samples = SpeakerNames.samples(utterances, perSpeaker: 2)
        #expect(samples == [
            SpeakerSample(label: remote1, texts: ["a", "b"]),
            SpeakerSample(label: .me, texts: ["me"]),
            SpeakerSample(label: remote2, texts: ["c"]),
        ])
    }

    @Test func 書いて読み戻せ使えない値は落とす() throws {
        let names = SpeakerNames([.me: "村本", remote1: "山田"])
        #expect(try JSONDecoder().decode(SpeakerNames.self, from: JSONEncoder().encode(names)) == names)
        let data = Data(#"[{"channel":"remote","speaker":1,"name":" 山田 "},{"channel":"remote","name":"不明"},{"channel":"remote","speaker":0,"name":"x"},{"channel":"me","name":""}]"#.utf8)
        #expect(try JSONDecoder().decode(SpeakerNames.self, from: data) == SpeakerNames([remote1: "山田"]))
    }

    @Test func 名前はtranscript_txtの行にだけ効く() {
        let names = SpeakerNames([remote1: "山田"])
        let u = Utterance(speaker: remote1, start: 0, end: 1, text: "どうも")
        #expect(u.minutesLine(.final, names: names) == "山田: どうも")
        #expect(u.minutesLine(.final) == "相手 1: どうも")
        #expect(TranscriptLog.minutesText([u], naming: .final, names: names) == "山田: どうも")
    }
}
