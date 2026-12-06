@testable import TranscriptDomain
import Testing

@Suite struct TimedParagraphsTests {
    @Test func 切れ端を時刻つきの段落にまとめ特殊な記号と空白を整える() {
        let pieces: [(start: Double, text: String)] = [
            (14.2, "<|en|><|transcribe|> So, once again,"),
            (16, "  my name is poteto.  "),
            (50, "Next part"),
            (51, "<|endoftext|>"),
            (3725, "late"),
        ]
        #expect(TimedParagraphs.format(pieces) == "[00:00:14] So, once again, my name is poteto. Next part\n\n[01:02:05] late\n")
        #expect(TimedParagraphs.format([]) == "")
    }

    @Test func 順番が前後しても時刻の順に並べる() {
        #expect(TimedParagraphs.format([(5, "b"), (1, "a")], seconds: 30) == "[00:00:01] a b\n")
    }

    @Test func 時刻() {
        #expect(TimedParagraphs.clock(0) == "00:00:00")
        #expect(TimedParagraphs.clock(-3) == "00:00:00")
        #expect(TimedParagraphs.clock(3725.9) == "01:02:05")
    }
}
