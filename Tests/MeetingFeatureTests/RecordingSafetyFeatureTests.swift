import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct RecordingSafetyFeatureTests {
    @Test func 録音中にディスクの空きが減ったらバナーに出し録音は続ける() async {
        let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        }
        await store.send(.event(.problem(.diskSpaceLow(.low)))) { $0.banner = .diskSpaceLow }
        await store.send(.event(.problem(.diskSpaceLow(.critical)))) { $0.banner = .diskSpaceCritical }
        #expect(store.state.phase == .recording(meta))
    }
}
