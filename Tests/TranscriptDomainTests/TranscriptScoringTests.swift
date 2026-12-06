import TranscriptDomain
import Testing

@Suite struct SpeechChunkingTests {
    @Test func 間が短く窓に収まる区間はつなぐ() {
        let spans = [TimeSpan(start: 0, end: 3), TimeSpan(start: 4, end: 6), TimeSpan(start: 7.5, end: 9)]
        #expect(SpeechChunking.chunks(spans) == [TimeSpan(start: 0, end: 9)])
    }

    @Test func 間が長ければ分ける() {
        let spans = [TimeSpan(start: 0, end: 3), TimeSpan(start: 5.5, end: 6)]
        #expect(SpeechChunking.chunks(spans) == spans)
    }

    @Test func 窓を超えるならつながずに分ける() {
        let spans = [TimeSpan(start: 0, end: 20), TimeSpan(start: 21, end: 30)]
        #expect(SpeechChunking.chunks(spans) == spans)
    }

    @Test func 順不同と長さゼロを受け付ける() {
        let spans = [TimeSpan(start: 4, end: 6), TimeSpan(start: 2, end: 2), TimeSpan(start: 0, end: 3)]
        #expect(SpeechChunking.chunks(spans) == [TimeSpan(start: 0, end: 6)])
    }
}

@Suite struct TranscriptDiarizationScoringTests {
    let reference = [
        ReferenceUtterance(speaker: "A", start: 0, end: 5, text: ""),
        ReferenceUtterance(speaker: "B", start: 5, end: 8, text: ""),
        ReferenceUtterance(speaker: "A", start: 8, end: 12, text: ""),
    ]

    @Test func 正解の話者は重なりのいちばん長い話者() {
        #expect(TranscriptDiarizationScoring.label(TimeSpan(start: 4, end: 8), reference: reference)?.speaker == "B")
        let mixed = TranscriptDiarizationScoring.label(TimeSpan(start: 3, end: 7), reference: reference)
        #expect(mixed?.speaker == "A")
        #expect(mixed?.purity == 0.5)
        #expect(TranscriptDiarizationScoring.label(TimeSpan(start: 20, end: 21), reference: reference) == nil)
    }

    @Test func 正解の区切りと違う発言を数と長さで採点する() {
        let hypothesis = [
            SpeakerSegment(speaker: "x", start: 0, end: 5),
            SpeakerSegment(speaker: "y", start: 5, end: 7.5),
            SpeakerSegment(speaker: "x", start: 7.5, end: 12),
        ]
        let transcript = [TimeSpan(start: 0, end: 4), TimeSpan(start: 4.5, end: 7), TimeSpan(start: 7, end: 12), TimeSpan(start: 30, end: 31)]
        let r = TranscriptDiarizationScoring.score(transcript: transcript, reference: reference, hypothesis: hypothesis)
        #expect(r.total == 3)
        #expect(r.dropped == 1)
        #expect(r.correct == 3)
        #expect(r.errorRate == 0)
    }

    @Test func 外れは長さで重みを付ける() {
        let hypothesis = [SpeakerSegment(speaker: "x", start: 0, end: 12)]
        let transcript = [TimeSpan(start: 0, end: 5), TimeSpan(start: 5, end: 8)]
        let r = TranscriptDiarizationScoring.score(transcript: transcript, reference: reference, hypothesis: hypothesis)
        #expect(r.correct == 1)
        #expect(r.total == 2)
        #expect(r.weightedErrorRate == 3.0 / 8.0)
        #expect(r.byDuration.map(\.total) == [0, 0, 1, 1, 0])
    }
}

@Suite struct MixedLineTests {
    let reference = [
        ReferenceUtterance(speaker: "A", start: 0, end: 5, text: ""),
        ReferenceUtterance(speaker: "B", start: 5, end: 8, text: ""),
    ]

    func words(from: Double, count: Int) -> [TimeSpan] {
        (0..<count).map { TimeSpan(start: from + Double($0) * 0.5, end: from + Double($0) * 0.5 + 0.5) }
    }

    @Test func 別の話者の語を数え重ならない語は数えない() {
        let w = words(from: 3, count: 6) + [TimeSpan(start: 20, end: 20.5)]
        #expect(TranscriptDiarizationScoring.foreignWords(w, speaker: "A", reference: reference) == 2)
        #expect(TranscriptDiarizationScoring.foreignWords(w, speaker: "B", reference: reference) == 4)
    }

    @Test func 別の話者の語が3語以上なら混在で取り違えと合わせて数える() {
        let hypothesis = [SpeakerSegment(speaker: "x", start: 0, end: 5), SpeakerSegment(speaker: "y", start: 5, end: 8)]
        let transcript = [TimeSpan(start: 1, end: 6.5), TimeSpan(start: 0, end: 6), TimeSpan(start: 5, end: 8), TimeSpan(start: 0, end: 2)]
        let lineWords = [words(from: 1, count: 11), words(from: 3, count: 6), words(from: 5, count: 6)]
        let r = TranscriptDiarizationScoring.score(transcript: transcript, words: lineWords, reference: reference, hypothesis: hypothesis)
        #expect(r.total == 4)
        #expect(r.correct == 4)
        #expect(r.mixedLines == 1)
        #expect(r.wrongOrMixed == 1)
        #expect(r.mixedRate == 0.25)
    }

    @Test func 取り違えかつ混在の行は1つと数える() {
        let hypothesis = [SpeakerSegment(speaker: "x", start: 0, end: 8)]
        let transcript = [TimeSpan(start: 3.5, end: 8), TimeSpan(start: 0, end: 3)]
        let lineWords = [words(from: 3.5, count: 9), []]
        let r = TranscriptDiarizationScoring.score(transcript: transcript, words: lineWords, reference: reference, hypothesis: hypothesis)
        #expect(r.total == 2)
        #expect(r.correct == 1)
        #expect(r.mixedLines == 1)
        #expect(r.wrongOrMixed == 1)
        #expect(r.wrongOrMixedRate == 0.5)
    }
}

@Suite struct BoundaryOffsetTests {
    @Test func いちばん近い点までの距離() {
        #expect(BoundaryOffset.nearest([0, 2.9, 10], to: [3, 1, 5]) == [1, 0.10000000000000009, 5])
        #expect(BoundaryOffset.nearest([1], to: []) == [])
    }

    @Test func 中央値() {
        #expect(BoundaryOffset.median([3, 1, 2]) == 2)
        #expect(BoundaryOffset.median([4, 1, 2, 3]) == 2.5)
        #expect(BoundaryOffset.median([]) == nil)
    }
}
