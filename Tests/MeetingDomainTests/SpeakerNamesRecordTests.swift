import Foundation
import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct SpeakerNamesRecordTests {
    @Test func 名前の無い会議の記録は前の形のまま書く() throws {
        let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))
        let text = String(decoding: try MeetingMeta.encode(meta), as: UTF8.self)
        #expect(text.contains("speakerNames") == false)
        var named = meta
        named.speakerNames = SpeakerNames([.me: "村本"])
        #expect(try MeetingMeta.decode(MeetingMeta.encode(named)) == named)
    }
}
