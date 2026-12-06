import Foundation
@testable import MeetingMCP
import Testing
import TranscriptDomain

@Suite struct TranscriptReadingTests {
    @Test func 書きかけの行と壊れた行を飛ばして読める行を返す() throws {
        let line = try TranscriptLog.line(Utterance(speaker: SpeakerLabel(channel: .me, number: nil), start: 1, end: 2, text: "はい\u{2028}そうです"))
        let result = TranscriptReading.parse("\(line)\n\n{壊れた\n\(line)\r\n{\"id\":")
        #expect(result.utterances.map(\.text) == ["はい\u{2028}そうです", "はい\u{2028}そうです"])
        #expect(result.skipped == 2)
        #expect(TranscriptReading.parse("") == TranscriptReading.Result(utterances: [], skipped: 0))
    }

    @Test func 乱択の行を混ぜても読める行の数と飛ばした数が合う() throws {
        let speakers = [SpeakerLabel(channel: .me, number: nil), SpeakerLabel(channel: .remote, number: 2), SpeakerLabel(channel: .room, number: 1)]
        try Randomized.forEach(seed: 7 << 40) { seed, random in
            var lines: [String] = []
            var good = 0
            var bad = 0
            for _ in 0 ..< Int.random(in: 0 ... 12, using: &random) {
                if Bool.random(using: &random) {
                    let utterance = Utterance(
                        speaker: speakers.randomElement(using: &random) ?? speakers[0], start: Double.random(in: 0 ... 3600, using: &random), end: 3601,
                        text: Randomized.string(&random)
                    )
                    lines.append(try TranscriptLog.line(utterance))
                    good += 1
                } else {
                    let junk = Randomized.string(&random).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !junk.isEmpty, (try? JSONDecoder().decode(Utterance.self, from: Data(junk.utf8))) == nil else { continue }
                    lines.append(junk)
                    bad += 1
                }
            }
            let result = TranscriptReading.parse(lines.joined(separator: "\n"))
            #expect(result.utterances.count == good, "seed \(seed)")
            #expect(result.skipped == bad, "seed \(seed)")
        }
    }
}
