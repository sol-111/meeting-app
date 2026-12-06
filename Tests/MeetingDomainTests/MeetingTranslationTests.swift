import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

@Suite struct MeetingLanguageTests {
    @Test func 訳す先は他方の言語で認識は地域つきの識別子() {
        #expect(MeetingLanguage.japanese.translationTarget == .english)
        #expect(MeetingLanguage.english.translationTarget == .japanese)
        #expect(MeetingLanguage.japanese.speechLocaleIdentifier == "ja_JP")
        #expect(MeetingLanguage.english.speechLocaleIdentifier == "en_US")
        #expect(MeetingLanguage.english.code == "en")
    }

    @Test func 英語の会議だけ質問の指示に日本語で書くと足す() {
        let at = Date(timeIntervalSince1970: 0)
        let rule = "- 日本語で書く。固有名詞は原文のまま。"
        let chat = ChatPrompt.meeting(question: "q", transcript: "t", history: [], startedAt: at, endedAt: nil, tags: [], language: .english)
        #expect(chat.components(separatedBy: "\n").contains(rule))
        #expect(ChatPrompt.meeting(question: "q", transcript: "t", history: [], startedAt: at, endedAt: nil, tags: []).contains("日本語で書く") == false)
    }
}

@Suite struct MeetingTranslationSetupTests {
    @Test func 前の形の記録は日本語で訳さない() throws {
        let old = #"{"scene":"web","tags":[],"advisorEnabled":false}"#
        let setup = try JSONDecoder().decode(MeetingSetup.self, from: Data(old.utf8))
        #expect(setup.language == .japanese)
        #expect(setup.translate == false)
        let unknown = #"{"scene":"web","advisorEnabled":false,"language":"fr","translate":true}"#
        let other = try JSONDecoder().decode(MeetingSetup.self, from: Data(unknown.utf8))
        #expect(other.language == .japanese)
        #expect(other.translate)
    }

    @Test func 会議の言語と訳を出すは記録に往復する() throws {
        let setup = MeetingSetup(scene: .inPerson, language: .english, translate: true)
        let meta = MeetingMeta(id: "2026-12-01_100000", setup: setup, startedAt: Date(timeIntervalSince1970: 0))
        #expect(try MeetingMeta.decode(MeetingMeta.encode(meta)).setup == setup)
    }

    @Test func 開始の選択は言語と訳を引き継ぎ無ければ既定にする() throws {
        let preferences = MeetingPreferences(microphone: .builtIn, language: .english, translate: true)
        #expect(try MeetingPreferences.decode(MeetingPreferences.encode(preferences)) == preferences)
        #expect(try MeetingPreferences.decode(Data(#"{"microphone":"builtIn"}"#.utf8)) == MeetingPreferences(microphone: .builtIn))
        #expect(try MeetingPreferences.decode(Data(#"{"language":"xx","translate":false}"#.utf8)) == MeetingPreferences())
    }

    @Test func 型の違う項目は既定にして記録も開始の選択も読める() throws {
        let setupJSON = #"{"scene":"web","advisorEnabled":false,"microphone":3,"liveDraft":"yes","language":true,"translate":"on","minutesType":1}"#
        let setup = try JSONDecoder().decode(MeetingSetup.self, from: Data(setupJSON.utf8))
        #expect(setup.microphone == .auto)
        #expect(setup.language == .japanese)
        #expect(setup.translate == false)
        let preferences = #"{"microphone":[1],"language":2,"translate":"yes","minutesType":false}"#
        #expect(try MeetingPreferences.decode(Data(preferences.utf8)) == MeetingPreferences())
    }
}

@Suite struct TranslationLogTests {
    let speaker = SpeakerLabel(channel: .remote, number: 1)

    @Test func 行は往復し同じ発言はあとの訳を使う() throws {
        let lines = try [
            TranslationLog.line(TranslatedLine(id: uid(1), text: "最初")),
            TranslationLog.line(TranslatedLine(id: uid(2), text: "Second\nline")),
            TranslationLog.line(TranslatedLine(id: uid(1), text: "直した")),
        ]
        #expect(lines.allSatisfy { !$0.contains("\n") })
        let parsed = TranslationLog.parse(lines.joined(separator: "\n") + "\n\n")
        #expect(parsed.translations == [uid(1): "直した", uid(2): "Second\nline"])
        #expect(parsed.dropped == 0)
    }

    @Test func 行の中の改行以外の行区切りの文字で行を分けない() throws {
        let text = "a\u{2028}b\u{2029}c\u{0085}d\r"
        let line = try TranslationLog.line(TranslatedLine(id: uid(5), text: text))
        let parsed = TranslationLog.parse(line + "\n" + line + "\n")
        #expect(parsed.translations == [uid(5): text])
        #expect(parsed.dropped == 0)
    }

    @Test func 読めない行は飛ばして数える() throws {
        let good = try TranslationLog.line(TranslatedLine(id: uid(3), text: "訳"))
        let parsed = TranslationLog.parse("{\n\(good)\n{\"id\":\"x\",\"text\":\"a\"}\n{\"id\":\"\(uid(4).uuidString)\"}")
        #expect(parsed.translations == [uid(3): "訳"])
        #expect(parsed.dropped == 3)
    }

    @Test func まだ訳していない本文のある発言だけを順に返し訳と組にする() {
        let a = Utterance(id: uid(1), speaker: speaker, start: 0, end: 1, text: "Hello")
        let b = Utterance(id: uid(2), speaker: speaker, start: 1, end: 2, text: " \n")
        let c = Utterance(id: uid(3), speaker: speaker, start: 2, end: 3, text: "Thanks")
        let d = Utterance(id: uid(4), speaker: speaker, start: 3, end: 4, text: "Bye")
        let missing = TranslationLog.missing([a, b, c, d], translated: [uid(3): "ありがとう"])
        #expect(missing.map(\.id) == [uid(1), uid(4)])
        #expect(TranslationLog.pair(missing, ["こんにちは"]) == [TranslatedLine(id: uid(1), text: "こんにちは")])
    }

    @Test func 訳のファイルは文字起こしに合わせる() {
        #expect(TranscriptSource.live.translationFile == .liveTranslation)
        #expect(TranscriptSource.final.translationFile == .translation)
        #expect(MeetingFile.liveTranslation.rawValue == "translation.live.jsonl")
        #expect(MeetingFile.translation.rawValue == "translation.jsonl")
    }

    @Test func 乱択の行でも落ちず読めた訳は書いた発言のもの() throws {
        var random = SplitMix(seed: 0x5452_414E_534C)
        let good = try TranslationLog.line(TranslatedLine(id: uid(9), text: "訳"))
        let pieces = ["{", "}", "\"", ":", ",", "\"id\"", "\"text\"", "\n", "\\", "😀", "null", uid(9).uuidString, "訳", good]
        for round in 0..<300 {
            let count = Int.random(in: 0...30, using: &random)
            let text = (0..<count).map { _ in pieces.randomElement(using: &random) ?? "" }.joined()
            let parsed = TranslationLog.parse(text)
            #expect(parsed.translations.keys.allSatisfy { $0 == uid(9) }, "round \(round): \(text)")
            #expect(parsed.dropped >= 0)
        }
    }
}
