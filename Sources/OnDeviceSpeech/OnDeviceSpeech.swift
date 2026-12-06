@preconcurrency import AVFoundation
import Foundation
import Speech

/// macOS の端末内の音声認識（SpeechAnalyzer・SpeechTranscriber）の準備と、ファイルの文字起こし。
/// アプリの事情を持たない（使う側が言語と、利用者に見せる文を決める。docs/decisions/2026-11-16_claude-cli-kit.md の 5e）。
/// 認識のモデルが入っていなければ Apple から落とすが、声と文字は外へ送らない
public enum OnDeviceSpeech {
    /// 日本語（よく使う値。使う側が `Locale` を渡す）
    public static let japanese = Locale(identifier: "ja_JP")

    /// 認識を始められない・続けられない理由
    public enum Failure: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
        /// この Mac では端末内の認識を使えない
        case unavailable
        /// その言語に対応していない
        case unsupportedLocale(String)
        /// 音声ファイルを読めない
        case unreadableFile(detail: String)

        public var errorDescription: String? {
            switch self {
            case .unavailable: "この Mac では端末内の音声認識を使えません"
            case let .unsupportedLocale(identifier): "端末内の音声認識が \(identifier) に対応していません"
            case let .unreadableFile(detail): "音声ファイルを読めません（\(detail)）"
            }
        }

        public var description: String { errorDescription ?? "" }
    }

    /// 言語が使えるかを確かめ、認識のモデルが無ければ入れる（入れる前に `onDownload` を呼ぶ）。
    /// `locale` は `transcriber` を作ったときと同じものを渡す
    public static func prepare(_ transcriber: SpeechTranscriber, locale: Locale, onDownload: @Sendable () -> Void = {}) async throws {
        guard SpeechTranscriber.isAvailable else { throw Failure.unavailable }
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else { throw Failure.unsupportedLocale(locale.identifier) }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onDownload()
            try await request.downloadAndInstall()
        }
    }

    /// 音声ファイルを文字にする（確かめ終えた文だけをつなぐ）。認識が端末の中で動くかの確認に使う
    public static func transcribe(file: URL, locale: Locale, onDownload: @Sendable () -> Void = {}) async throws -> String {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        try await prepare(transcriber, locale: locale, onDownload: onDownload)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: file)
        } catch {
            throw Failure.unreadableFile(detail: error.localizedDescription)
        }
        let collected = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
            return text
        }
        // 認識が途中で失敗したとき・呼んだ側が止めたときに、結果を読む側も止める
        defer { collected.cancel() }
        if let last = try await analyzer.analyzeSequence(from: audioFile) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collected.value
    }
}
