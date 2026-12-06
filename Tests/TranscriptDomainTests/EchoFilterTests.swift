import Foundation
@testable import TranscriptDomain
import Testing

@Suite struct EchoFilterTests {
    func mic(_ text: String, _ start: Double, _ end: Double) -> Utterance {
        Utterance(speaker: .me, start: start, end: end, text: text)
    }

    func remote(_ text: String, _ start: Double, _ end: Double) -> Utterance {
        Utterance(speaker: SpeakerLabel(channel: .remote, number: 1), start: start, end: end, text: text)
    }

    @Test func 時刻が重なり文面が近ければ落とす() {
        let r = [remote("来週の水曜日までに見積もりをお送りします", 10, 14)]
        #expect(EchoFilter.isEcho(mic("来週の水曜までに見積もりをお送りします", 10.3, 14.2), remote: r))
    }

    @Test func 相手の1発言の一部だけが入っても落とす() {
        let r = [remote("まず前提として、来週の水曜日までに見積もりをお送りしますので、ご確認ください", 10, 20)]
        #expect(EchoFilter.isEcho(mic("見積もりをお送りしますので", 14, 16), remote: r))
    }

    @Test func 相手の発言が2つに分かれていてもつないで比べる() {
        let r = [remote("見積もりは", 10, 11), remote("来週お送りします", 11, 13)]
        #expect(EchoFilter.isEcho(mic("見積もりは来週お送りします", 10.2, 13), remote: r))
    }

    @Test func 相づちのような短い発言は落とさない() {
        let r = [remote("はい、そうですね", 10, 11)]
        #expect(EchoFilter.isEcho(mic("そうですね", 10, 11), remote: r) == false)
    }

    @Test func 時刻のずれが大きい復唱は落とさない() {
        let r = [remote("来週の水曜日までに見積もりをお送りします", 10, 14)]
        #expect(EchoFilter.isEcho(mic("来週の水曜日までに見積もりをお送りします", 15.5, 18), remote: r) == false)
        #expect(EchoFilter.isEcho(mic("来週の水曜日までに見積もりをお送りします", 4, 8.9), remote: r) == false)
    }

    @Test func 文面が遠ければ落とさない() {
        let r = [remote("来週の水曜日までに見積もりをお送りします", 10, 14)]
        #expect(EchoFilter.isEcho(mic("それでは金額の内訳を教えてください", 10, 14), remote: r) == false)
        #expect(EchoFilter.isEcho(mic("お送りしますとのことですが、こちらからも資料を出したいと思います", 10, 16), remote: r) == false)
    }

    @Test func 相手の文が句読点だけなら落とさない() {
        #expect(EchoFilter.isEcho(mic("来週の水曜日までに", 10, 12), remote: [remote("。", 10, 12)]) == false)
        #expect(EchoFilter.isEcho(mic("来週の水曜日までに", 10, 12), remote: []) == false)
    }

    @Test func マイク側だけを絞り相手の経路の発言は残す() {
        let r = [remote("来週の水曜日までに見積もりをお送りします", 10, 14)]
        let own = mic("では内訳もお願いできますか", 15, 17)
        let echo = mic("来週の水曜日までに見積もりをお送りします", 10.2, 14)
        let other = remote("はい", 18, 19)
        #expect(EchoFilter.filter(mic: [echo, own, other], remote: r) == [own, other])
    }

    @Test func 近さの計算() {
        #expect(EchoFilter.similarity(Array("abc"), within: Array("xxabcxx")) == 1)
        #expect(EchoFilter.similarity(Array(""), within: Array("abc")) == 0)
        #expect(EchoFilter.similarity(Array("abc"), within: Array("")) == 0)
        #expect(EchoFilter.similarity(Array("abcd"), within: Array("abxd")) == 0.75)
        #expect(EchoFilter.similarity(Array("abcdef"), within: Array("z")) == 0)
    }
}

@Suite struct TextFoldTests {
    @Test func 全角半角と大文字小文字と空白をそろえ記号は選んで除く() {
        #expect(TextFold.fold("Ａｂ　Ｃ？") == "abc?")
        #expect(TextFold.fold("Ａｂ　Ｃ？-x", dropPunctuation: true) == "abcx")
        #expect(TextFold.fold("ｶﾞ") == "ガ")
    }
}
