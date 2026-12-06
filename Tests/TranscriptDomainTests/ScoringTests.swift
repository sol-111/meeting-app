import TranscriptDomain
import Testing

@Suite struct CharacterErrorRateTests {
    @Test func 句読点と空白と全角半角の違いは誤りに数えない() {
        #expect(CharacterErrorRate.normalize("本日は、ＡＢＣの件です。 OK!") == "本日はabcの件ですok")
        #expect(CharacterErrorRate.compute(reference: "見積もりの前提を確認します。", hypothesis: "見積もりの前提を確認します").edits == 0)
    }

    @Test func 置換挿入削除を1つずつ数える() {
        let r = CharacterErrorRate.compute(reference: "かきくけこ", hypothesis: "かきさけこえ")
        #expect(r.edits == 2)
        #expect(r.referenceLength == 5)
        #expect(r.rate == 0.4)
        #expect(CharacterErrorRate.compute(reference: "あい", hypothesis: "").edits == 2)
        #expect(CharacterErrorRate.compute(reference: "", hypothesis: "").rate == 0)
        #expect(CharacterErrorRate.compute(reference: "", hypothesis: "あ").rate == 1)
    }
}

@Suite struct SpeakerAssignmentTests {
    let segments = [
        SpeakerSegment(speaker: "s1", start: 0, end: 4),
        SpeakerSegment(speaker: "s2", start: 3, end: 8),
        SpeakerSegment(speaker: "s3", start: 10, end: 12),
    ]

    @Test func 区間1つとだけ重なればその話者() {
        #expect(SpeakerAssignment.assign(start: 0.5, end: 2, segments: segments) == "s1")
    }

    @Test func 複数と重なれば重なりの長い話者() {
        #expect(SpeakerAssignment.assign(start: 2, end: 6, segments: segments) == "s2")
    }

    @Test func 重なりが同じ長さなら直前の話者で無ければ先に始まった区間() {
        #expect(SpeakerAssignment.assign(start: 3, end: 4, segments: segments, previous: "s2") == "s2")
        #expect(SpeakerAssignment.assign(start: 3, end: 4, segments: segments) == "s1")
    }

    @Test func 重ならなければ近くの区間の話者で無ければ不明() {
        #expect(SpeakerAssignment.assign(start: 9.2, end: 9.6, segments: segments) == "s3")
        #expect(SpeakerAssignment.assign(start: 13.5, end: 14, segments: segments) == nil)
    }
}

@Suite struct DiarizationScoringTests {
    let reference = [
        ReferenceUtterance(speaker: "A", start: 0, end: 3, text: ""),
        ReferenceUtterance(speaker: "B", start: 3.5, end: 6, text: ""),
        ReferenceUtterance(speaker: "A", start: 6.5, end: 9, text: ""),
    ]

    @Test func 番号が違っても対応付けて当たりを数える() {
        let hyp = [
            SpeakerSegment(speaker: "S_1", start: 0, end: 3),
            SpeakerSegment(speaker: "S_0", start: 3.5, end: 6),
            SpeakerSegment(speaker: "S_1", start: 6.5, end: 9),
        ]
        let r = DiarizationScoring.score(reference: reference, hypothesis: hyp)
        #expect(r.correct == 3)
        #expect(r.mapping == ["S_1": "A", "S_0": "B"])
        #expect(r.hypothesisSpeakers == 2)
    }

    @Test func 話者をまとめてしまえば外れを数える() {
        let hyp = [SpeakerSegment(speaker: "S_0", start: 0, end: 9)]
        let r = DiarizationScoring.score(reference: reference, hypothesis: hyp)
        #expect(r.correct == 2)
        #expect(abs(r.errorRate - 1.0 / 3.0) < 1e-9)
    }
}

@Suite struct DiarizationBreakdownTests {
    let reference = [
        ReferenceUtterance(speaker: "X", start: 0, end: 6, text: ""),
        ReferenceUtterance(speaker: "Y", start: 2, end: 2.5, text: ""),
        ReferenceUtterance(speaker: "X", start: 6.5, end: 18, text: ""),
        ReferenceUtterance(speaker: "Y", start: 20, end: 23, text: ""),
        ReferenceUtterance(speaker: "Z", start: 30, end: 31.5, text: ""),
        ReferenceUtterance(speaker: "X", start: 40, end: 40.5, text: ""),
    ]
    let hypothesis = [
        SpeakerSegment(speaker: "h0", start: 0, end: 18),
        SpeakerSegment(speaker: "h1", start: 20, end: 23),
        SpeakerSegment(speaker: "h1", start: 30, end: 31.5),
    ]

    @Test func 発言ごとの割り当てと当たり外れを返す() {
        let mapping = DiarizationScoring.score(reference: reference, hypothesis: hypothesis).mapping
        let outcomes = DiarizationScoring.outcomes(reference: reference, hypothesis: hypothesis, mapping: mapping)
        #expect(outcomes.map(\.correct) == [true, false, true, true, false, false])
        #expect(outcomes.map(\.predicted) == ["X", "X", "X", "Y", "Y", nil])
        #expect(outcomes[5].assigned == nil)
        #expect(DiarizationScoring.score(reference: reference, hypothesis: hypothesis).correct == 3)
    }

    @Test func 採点の上限は長い発言の中に入った短い発言を外れに数える() {
        let ceiling = DiarizationScoring.ceiling(reference: reference)
        #expect(ceiling.correct == 5)
        #expect(ceiling.total == 6)
        let apart = [
            ReferenceUtterance(speaker: "X", start: 0, end: 3, text: ""),
            ReferenceUtterance(speaker: "Y", start: 3.5, end: 6, text: ""),
        ]
        #expect(DiarizationScoring.ceiling(reference: apart).errorRate == 0)
    }

    @Test func 話者は発言の多い順の番号で集計する() {
        let r = DiarizationBreakdown.analyze(reference: reference, hypothesis: hypothesis)
        #expect(r.bySpeaker == [
            .init(label: "話者1", correct: 2, total: 3),
            .init(label: "話者2", correct: 1, total: 2),
            .init(label: "話者3", correct: 0, total: 1),
        ])
        #expect(r.bySpeaker[1].errorRate == 0.5)
    }

    @Test func 長さと入れ替わりと重なりで分ける() {
        let r = DiarizationBreakdown.analyze(reference: reference, hypothesis: hypothesis)
        #expect(r.byDuration == [
            .init(label: "1 秒未満", correct: 0, total: 2),
            .init(label: "1〜2 秒", correct: 0, total: 1),
            .init(label: "2〜5 秒", correct: 1, total: 1),
            .init(label: "5〜10 秒", correct: 1, total: 1),
            .init(label: "10 秒以上", correct: 1, total: 1),
        ])
        #expect(r.byTurn == [.init(label: "話者が替わった直後", correct: 3, total: 6), .init(label: "同じ話者の続き")])
        #expect(r.byOverlap == [.init(label: "別の話者の発言と重なる", correct: 1, total: 2), .init(label: "重ならない", correct: 2, total: 4)])
    }

    @Test func 当てた先の表は対応なしと不明を最後の2列に置く() {
        let r = DiarizationBreakdown.analyze(reference: reference, hypothesis: hypothesis)
        #expect(r.confusion == [
            [2, 0, 0, 0, 1],
            [1, 1, 0, 0, 0],
            [0, 1, 0, 0, 0],
        ])
        let extra = hypothesis + [SpeakerSegment(speaker: "h2", start: 40, end: 40.5)]
        #expect(DiarizationBreakdown.analyze(reference: reference, hypothesis: extra).confusion[0] == [2, 0, 0, 1, 0])
    }

    @Test func 長さで重みを付けた割合は短い発言の外れを小さく数える() {
        let r = DiarizationBreakdown.analyze(reference: reference, hypothesis: hypothesis)
        #expect(abs(r.weightedErrorRate - 2.5 / 23.0) < 1e-9)
        #expect(DiarizationBreakdown.analyze(reference: [], hypothesis: []).weightedErrorRate == 0)
        #expect(DiarizationBreakdown.Tally(label: "").errorRate == 0)
    }
}
