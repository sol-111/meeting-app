import Foundation
import OnDeviceSpeech
import Testing

@Suite struct OnDeviceSpeechTests {
    @Test func 失敗の文に言語と理由を入れる() {
        #expect(OnDeviceSpeech.Failure.unavailable.localizedDescription == "この Mac では端末内の音声認識を使えません")
        #expect(OnDeviceSpeech.Failure.unsupportedLocale("ja_JP").localizedDescription == "端末内の音声認識が ja_JP に対応していません")
        #expect(OnDeviceSpeech.Failure.unreadableFile(detail: "x").localizedDescription == "音声ファイルを読めません（x）")
        // 検証用の CLI は "\(error)" で出すので、文が出る
        #expect("\(OnDeviceSpeech.Failure.unavailable)" == "この Mac では端末内の音声認識を使えません")
    }

    @Test func 日本語の値() {
        #expect(OnDeviceSpeech.japanese.identifier == "ja_JP")
    }
}
