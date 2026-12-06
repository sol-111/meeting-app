import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct VoiceStatusTests {
    @Test func 録った音から声のある窓だけを選ぶ() {
        let rate = 16_000.0
        let loud = [Float](repeating: 0.1, count: Int(4 * rate))
        let quiet = [Float](repeating: 0.0001, count: Int(4 * rate))
        let spans = VoiceEnrollment.spans(loud + quiet + loud + Array(loud.prefix(Int(rate))))
        #expect(spans == [TimeSpan(start: 0, end: 4), TimeSpan(start: 8, end: 12), TimeSpan(start: 12, end: 13)])
        #expect(VoiceEnrollment.spans([]).isEmpty)
    }

    @Test func 十六キロヘルツにする() {
        let up = (0..<48).map { Float($0 / 3) }
        #expect(VoiceEnrollment.resample(up, from: 48_000) == (0..<16).map(Float.init))
        let same: [Float] = [1, 2, 3]
        #expect(VoiceEnrollment.resample(same, from: 16_000) == same)
        let odd = VoiceEnrollment.resample([Float](repeating: 0.5, count: 441), from: 44_100)
        #expect(odd.count == 160)
        #expect(odd.allSatisfy { abs($0 - 0.5) < 1e-6 })
        #expect(VoiceEnrollment.resample([1], from: 0).isEmpty)
    }

    @Test func 覚えた声のようすは数だけ() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let status = VoiceStatus(VoiceProfile(enabled: false, voice: SelfVoice(vector: [1, 0], meetings: 3, seconds: 95, updatedAt: date)))
        #expect(status == VoiceStatus(enabled: false, meetings: 3, seconds: 95, updatedAt: date))
        #expect(status.learned)
        #expect(!VoiceStatus(VoiceProfile()).learned)
    }

    @Test func 会議の記録は声で付けた自分を読み書きする() throws {
        let label = SpeakerLabel(channel: .inPerson, number: 2)
        var meta = MeetingMeta(id: "2026-12-06_1000", setup: MeetingSetup(scene: .inPerson), startedAt: Date(timeIntervalSince1970: 1_800_000_000))
        meta.speakerNames.set(label, "自分")
        meta.voiceSelf = label
        let back = try MeetingMeta.decode(MeetingMeta.encode(meta))
        #expect(back == meta)
        #expect(back.automaticSelf == label)
        meta.speakerNames.set(label, "佐藤")
        #expect(meta.automaticSelf == nil)
        // 前の版の記録（voiceSelf が無い・壊れている）も読める
        var json = try JSONSerialization.jsonObject(with: MeetingMeta.encode(meta)) as? [String: Any] ?? [:]
        json["voiceSelf"] = "x"
        #expect(try MeetingMeta.decode(JSONSerialization.data(withJSONObject: json)).voiceSelf == nil)
    }
}
