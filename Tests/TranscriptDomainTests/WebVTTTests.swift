@testable import TranscriptDomain
import Testing

@Suite struct WebVTTTests {
    @Test func Teamsの文字起こしを話者と時刻つきで読む() throws {
        let vtt = """
        WEBVTT\r
        \r
        0a1b2c/12-0\r
        00:00:01.250 --> 00:00:04.000\r
        <v 山田 太郎>本日はよろしくお願いします。</v>\r
        \r
        0a1b2c/13-0\r
        01:02:03.500 --> 01:02:05.000\r
        <v 佐藤>はい、お願いします。</v>\r
        """
        let u = try WebVTT.parse(vtt)
        #expect(u == [
            ReferenceUtterance(speaker: "山田 太郎", start: 1.25, end: 4, text: "本日はよろしくお願いします。"),
            ReferenceUtterance(speaker: "佐藤", start: 3723.5, end: 3725, text: "はい、お願いします。"),
        ])
    }

    @Test func 話者のタグが無くても本文は読み分単位の時刻も読む() throws {
        let u = try WebVTT.parse("WEBVTT\n\n00:05.000 --> 00:06.500 align:start\nこんにちは\n")
        #expect(u == [ReferenceUtterance(speaker: "", start: 5, end: 6.5, text: "こんにちは")])
    }

    @Test func WebVTTでなければ止め時刻が壊れていれば止める() {
        #expect(throws: WebVTT.Failure.notWebVTT) { try WebVTT.parse("1\n00:00:01,000 --> 00:00:02,000\nx") }
        #expect(throws: WebVTT.Failure.badTimestamp("aa:bb")) { try WebVTT.parse("WEBVTT\n\naa:bb --> 00:00:02.000\nx") }
    }
}

@Suite struct WebVTTRandomizedTests {
    @Test func 乱択の入力でも落ちず読めた発言は形が整っている() {
        var random = SplitMix(seed: 0x5745_4256_5454)
        let pieces = [
            "WEBVTT", "\n", "\n\n", "\r\n", "-->", " --> ", "00:00:01.000", "00:01,5", "99:59:59.999", "1:2:3:4", "<v 山田>", "<v.a 佐藤>", "</v>",
            "<v ", ">", "<b>", "&amp;", "NOTE", "名前: ", "本文", " ", "1", "\u{FEFF}", "😀", "-1:00.0", "nan", "inf", "1e9", ":", ".",
        ]
        for round in 0..<1000 {
            let count = Int.random(in: 0...40, using: &random)
            let text = (0..<count).map { _ in pieces.randomElement(using: &random) ?? "" }.joined()
            let utterances: [ReferenceUtterance]
            do {
                utterances = try WebVTT.parse(text)
            } catch {
                #expect(error is WebVTT.Failure, "round \(round): \(text)")
                continue
            }
            for u in utterances {
                #expect(u.start.isFinite && u.start >= 0 && u.end.isFinite && u.end >= 0, "round \(round): \(text)")
                #expect(u.text.isEmpty == false && u.text == u.text.trimmingCharacters(in: .whitespacesAndNewlines), "round \(round): \(text)")
                #expect(u.text.contains("<v ") == false && u.speaker.contains(">") == false, "round \(round): \(text)")
            }
        }
    }

    @Test func 書いた字幕を読むと同じ話者と時刻と本文に戻る() throws {
        var random = SplitMix(seed: 0x5254_5654_5454)
        for round in 0..<200 {
            let cues = VTTCue.random(count: Int.random(in: 0...30, using: &random), using: &random)
            let newline = Bool.random(using: &random) ? "\n" : "\r\n"
            let read = try WebVTT.parse(VTTCue.webVTT(cues, newline: newline))
            #expect(read.count == cues.count, "round \(round)")
            for (u, cue) in zip(read, cues) {
                #expect(u.speaker == cue.speaker && u.text == cue.text, "round \(round)")
                #expect(abs(u.start - Double(cue.startMillis) / 1000) < 1e-6 && abs(u.end - Double(cue.endMillis) / 1000) < 1e-6, "round \(round)")
            }
        }
    }

    @Test func 時刻は時と分と秒の形だけを読み数でない欄は止める() throws {
        #expect(try WebVTT.seconds("01:02:03.500") == 3723.5)
        #expect(try WebVTT.seconds(" 02:03,25 ") == 123.25)
        for bad in ["nan", "00:nan", "00:inf", "00:-1.0", "-1:00.0", "1:2:3:4", "", "00:", "x:00.0"] {
            #expect(throws: WebVTT.Failure.self, "\(bad)") { try WebVTT.seconds(bad) }
        }
    }
}
