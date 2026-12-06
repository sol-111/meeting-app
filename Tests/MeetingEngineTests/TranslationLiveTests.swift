import Foundation
import MeetingDomain
@testable import MeetingEngine
import OnDeviceSpeech
import Testing
import TranscriptDomain

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HQ_TRANSLATION"] == "1"))
struct TranslationLiveTests {
    @Test func 英語の発言を日本語に日本語の発言を英語に訳す() async throws {
        let translator = MeetingTranslator.live()
        #expect(await translator.readiness(.english) == .installed)
        #expect(await translator.readiness(.japanese) == .installed)
        let english = ["Let's review the budget for the next quarter.", "Can we ship the beta by Friday?"]
        let japanese = try await translator.translate(english, .english)
        #expect(japanese.count == 2)
        #expect(japanese[0].contains("予算"), "訳: \(japanese)")
        let back = try await translator.translate(["来週までに見積もりを出します。"], .japanese)
        #expect(back.first?.lowercased().contains("week") == true, "訳: \(back)")
    }

    @Test func 一つの口で十行を続けて訳せる() async throws {
        let translator = MeetingTranslator.live()
        for index in 1...10 {
            let japanese = try await translator.translate(["This is line number \(index) of the meeting."], .english)
            #expect(japanese.count == 1)
        }
    }

    @Test func sayで作った英語の声をen_USで文字にできる() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hq-translation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "say.aiff")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", file.path, "Please send the estimate by next Wednesday"]
        try say.run()
        say.waitUntilExit()
        #expect(say.terminationStatus == 0)

        let text = try await OnDeviceSpeech.transcribe(file: file, locale: Locale(identifier: MeetingLanguage.english.speechLocaleIdentifier))
        #expect(text.lowercased().contains("estimate"), "認識結果: \(text)")
    }
}
