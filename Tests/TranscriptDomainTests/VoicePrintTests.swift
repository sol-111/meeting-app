import Foundation
import Testing
@testable import TranscriptDomain

/// 種を固定した乱数で、長さ 1 の 256 次元の並びを作る
func randomUnit(_ random: inout SplitMix, dimension: Int = 256) -> [Float] {
    let v = (0..<dimension).map { _ in Float.random(in: -1...1, using: &random) }
    return VoiceMath.normalized(v) ?? v
}

/// `base` に小さな揺れを足す（同じ人の別の録音のつもり）
func jitter(_ base: [Float], _ amount: Float, _ random: inout SplitMix) -> [Float] {
    VoiceMath.normalized(base.map { $0 + Float.random(in: -amount...amount, using: &random) }) ?? base
}

@Suite struct VoicePrintTests {
    @Test func 重心は長さで重みを付けて長さ1にする() throws {
        let a: [Float] = [1, 0], b: [Float] = [0, 1]
        let c = try #require(VoiceCentroid.make([(a, 9), (b, 3)]))
        #expect(c.seconds == 12)
        #expect(abs(VoiceMath.norm(c.vector) - 1) < 1e-6)
        // 9:3 の重み
        #expect(abs(Double(c.vector[0] / c.vector[1]) - 3) < 1e-5)
    }

    @Test func 二秒未満の区間は捨て合計が十秒に満たなければ作らない() {
        let a: [Float] = [1, 0]
        #expect(VoiceCentroid.make([(a, 1.9), (a, 9)]) == nil)
        #expect(VoiceCentroid.make([(a, 1.9), (a, 9), (a, 1)]) == nil)
        #expect(VoiceCentroid.make([(a, 2), (a, 8)]) != nil)
        #expect(VoiceCentroid.make([]) == nil)
        // 0 の並び・長さ違いは混ぜない
        #expect(VoiceCentroid.make([([0, 0], 20)]) == nil)
        #expect(VoiceCentroid.make([(a, 10), ([1, 0, 0], 30)])?.seconds == 10)
    }

    @Test func 区間は長いものを八秒ずつに切り短いものを捨て上限まで() {
        let spans = [
            TimeSpan(start: 0, end: 1.5), TimeSpan(start: 10, end: 27), TimeSpan(start: 40, end: 43),
        ]
        let picked = VoiceSpans.pick(spans)
        // 10〜27 秒は 8 秒・8 秒・1 秒に切り、1 秒は捨てる
        #expect(picked == [TimeSpan(start: 10, end: 18), TimeSpan(start: 18, end: 26), TimeSpan(start: 40, end: 43)])
        let many = (0..<40).map { TimeSpan(start: Double($0) * 10, end: Double($0) * 10 + 2 + Double($0) * 0.1) }
        let top = VoiceSpans.pick(many)
        #expect(top.count == VoiceTuning.maxSegments)
        // 長い順に選んで、時刻の順に並べる
        #expect(top.first?.start == Double(40 - VoiceTuning.maxSegments) * 10)
        #expect(top == top.sorted { $0.start < $1.start })
    }

    @Test func 話者ごとに区間を分ける() {
        let segments = [
            SpeakerSegment(speaker: "S1", start: 0, end: 5), SpeakerSegment(speaker: "S2", start: 5, end: 6),
            SpeakerSegment(speaker: "S1", start: 6, end: 9),
        ]
        let by = VoiceSpans.bySpeaker(segments)
        #expect(by["S1"] == [TimeSpan(start: 0, end: 5), TimeSpan(start: 6, end: 9)])
        #expect(by["S2"] == nil)
    }

    @Test func 乱択_自分に近い話者を1人だけ選ぶ() {
        var random = SplitMix(seed: 20261206)
        for _ in 0..<200 {
            let me = randomUnit(&random)
            let count = Int.random(in: 2...5, using: &random)
            let mine = Int.random(in: 1...count, using: &random)
            var speakers: [Int: VoiceCentroid] = [:]
            for n in 1...count {
                let v = n == mine ? jitter(me, 0.03, &random) : randomUnit(&random)
                speakers[n] = VoiceCentroid(vector: v, seconds: 30)
            }
            let (decision, scores) = VoiceMatch.decide(voice: me, speakers: speakers)
            #expect(decision.chosen == mine)
            #expect(decision.reason == .matched)
            #expect(scores.count == count)
        }
    }

    @Test func 乱択_自分がいなければ付けない() {
        var random = SplitMix(seed: 7)
        for _ in 0..<200 {
            let me = randomUnit(&random)
            let speakers = Dictionary(uniqueKeysWithValues: (1...4).map { ($0, VoiceCentroid(vector: randomUnit(&random), seconds: 20)) })
            let (decision, _) = VoiceMatch.decide(voice: me, speakers: speakers)
            #expect(decision.chosen == nil)
            #expect(decision.reason == .belowThreshold)
        }
    }

    @Test func 二人が同じくらい近ければ付けない() {
        var random = SplitMix(seed: 11)
        let me = randomUnit(&random)
        let speakers = [1: VoiceCentroid(vector: jitter(me, 0.02, &random), seconds: 20), 2: VoiceCentroid(vector: jitter(me, 0.02, &random), seconds: 20)]
        let (decision, _) = VoiceMatch.decide(voice: me, speakers: speakers)
        #expect(decision.chosen == nil)
        #expect(decision.reason == .tooClose)
        #expect(VoiceMatch.decide(voice: me, speakers: [:]).decision.reason == .noCandidates)
    }

    @Test func 下限と余白の境目() {
        let me: [Float] = [1, 0]
        func at(_ cos: Double) -> VoiceCentroid { VoiceCentroid(vector: [Float(cos), Float((1 - cos * cos).squareRoot())], seconds: 20) }
        #expect(VoiceMatch.decide(voice: me, speakers: [1: at(0.66)]).decision.chosen == 1)
        #expect(VoiceMatch.decide(voice: me, speakers: [1: at(0.64)]).decision.chosen == nil)
        #expect(VoiceMatch.decide(voice: me, speakers: [1: at(0.9), 2: at(0.74)]).decision.chosen == 1)
        #expect(VoiceMatch.decide(voice: me, speakers: [1: at(0.9), 2: at(0.76)]).decision.reason == .tooClose)
    }

    @Test func 覚えた声は回数で重みを付けて足し上限で止める() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var profile = VoiceProfile()
        profile.learn(VoiceCentroid(vector: [1, 0], seconds: 30), at: date)
        #expect(profile.voice?.meetings == 1)
        profile.learn(VoiceCentroid(vector: [0, 1], seconds: 10), at: date)
        let voice = try #require(profile.voice)
        #expect(voice.meetings == 2)
        #expect(voice.seconds == 40)
        // 1:1 で混ぜる
        #expect(abs(Double(voice.vector[0] - voice.vector[1])) < 1e-6)
        // 上限を超えると新しい分は 1/(上限+1) より軽くならない
        let old = SelfVoice(vector: [1, 0], meetings: 1000, seconds: 0, updatedAt: date)
        let next = old.merging(VoiceCentroid(vector: [0, 1], seconds: 10), at: date)
        let expected = 1 / (VoiceTuning.maxHistoryWeight + 1)
        let angle = atan2(Double(next.vector[1]), Double(next.vector[0]))
        #expect(abs(angle - atan2(expected, 1 - expected)) < 1e-4)
        // 次元が違えば置き換える
        #expect(old.merging(VoiceCentroid(vector: [0, 0, 1], seconds: 12), at: date).meetings == 1)
    }

    @Test func 置き場は壊れた所を捨てて読む() throws {
        #expect(try VoiceJSON.decode(VoiceProfile.self, Data("{}".utf8)) == VoiceProfile())
        let broken = #"{"version":1,"enabled":false,"voice":{"vector":"x"}}"#
        #expect(try VoiceJSON.decode(VoiceProfile.self, Data(broken.utf8)) == VoiceProfile(enabled: false))
        let zero = #"{"enabled":true,"voice":{"vector":[0,0],"meetings":1,"seconds":3,"updatedAt":"2026-12-06T00:00:00Z"}}"#
        #expect(try VoiceJSON.decode(VoiceProfile.self, Data(zero.utf8)).voice == nil)
        let profile = VoiceProfile(enabled: true, voice: SelfVoice(vector: [0.6, 0.8], meetings: 2, seconds: 40, updatedAt: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(try VoiceJSON.decode(VoiceProfile.self, VoiceJSON.encode(profile)) == profile)
        let voices = MeetingVoices(
            speakers: [.init(channel: .inPerson, number: 2, centroid: VoiceCentroid(vector: [1, 0], seconds: 12), score: 0.8)],
            decision: VoiceDecision(chosen: 2, reason: .matched, best: 0.8, second: 0.1), rejected: true
        )
        #expect(try VoiceJSON.decode(MeetingVoices.self, VoiceJSON.encode(voices)) == voices)
        #expect(try VoiceJSON.decode(MeetingVoices.self, Data(#"{"speakers":3}"#.utf8)) == MeetingVoices())
    }

    @Test func 名前を付け直したとき覚えるか外すかを決める() {
        let p1 = SpeakerLabel(channel: .inPerson, number: 1), p2 = SpeakerLabel(channel: .inPerson, number: 2)
        let r1 = SpeakerLabel(channel: .remote, number: 1)
        // 自動の「自分」をそのまま残す
        var keep = VoiceSelfNaming.apply(old: SpeakerNames([p1: "自分"]), new: SpeakerNames([p1: "自分", p2: "佐藤"]), automatic: p1)
        #expect(keep == .init(automatic: p1, learn: [], rejected: false))
        // 外す・変える
        keep = VoiceSelfNaming.apply(old: SpeakerNames([p1: "自分"]), new: SpeakerNames(), automatic: p1)
        #expect(keep == .init(automatic: nil, learn: [], rejected: true))
        keep = VoiceSelfNaming.apply(old: SpeakerNames([p1: "自分"]), new: SpeakerNames([p1: "佐藤", p2: "自分"]), automatic: p1)
        #expect(keep == .init(automatic: nil, learn: [p2], rejected: true))
        // 人が付けた「自分」だけを覚える（前から自分なら覚え直さない・相手の経路は見ない）
        keep = VoiceSelfNaming.apply(old: SpeakerNames(), new: SpeakerNames([p2: " 自分 ", r1: "自分"]), automatic: nil)
        #expect(keep == .init(automatic: nil, learn: [p2], rejected: false))
        keep = VoiceSelfNaming.apply(old: SpeakerNames([p2: "自分"]), new: SpeakerNames([p2: "自分"]), automatic: nil)
        #expect(keep.learn.isEmpty)
    }

    @Test func 乱択_話者の番号はbuildと同じ振り方() {
        var random = SplitMix(seed: 99)
        for _ in 0..<100 {
            let ids = ["S1", "S2", "S3", "S4"]
            var at = 0.0
            let segments = (0..<Int.random(in: 0...12, using: &random)).map { _ -> SpeakerSegment in
                let start = at
                at += Double.random(in: 0.5...6, using: &random)
                return SpeakerSegment(speaker: ids.randomElement(using: &random) ?? "S1", start: start, end: at)
            }
            let texts = (0..<Int.random(in: 0...10, using: &random)).map { _ -> RecognizedText in
                let s = Double.random(in: 0...max(1, at), using: &random)
                return RecognizedText(start: s, end: s + Double.random(in: 0...3, using: &random), text: Bool.random(using: &random) ? "はい" : " ")
            }
            let track = FinalTranscript.Track(channel: .inPerson, texts: texts, segments: segments)
            let numbers = FinalTranscript.speakerNumbers(track)
            let built = Set(FinalTranscript.build([track]).compactMap(\.speaker.number))
            #expect(Set(numbers.values) == built)
            if !numbers.isEmpty { #expect(Set(numbers.values) == Set(1...numbers.count)) }
        }
        #expect(FinalTranscript.speakerNumbers(FinalTranscript.Track(channel: .me, texts: [], segments: [])).isEmpty)
    }
}
