import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct LiveTranscriptFeatureTests {
    let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))

    @Test func 確定前の文は経路ごとに出し空なら消し録音を始め直すと空に戻す() async {
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.event(.partial(.remote, "来週の"))) { $0.partials = [.remote: "来週の"] }
        await store.send(.event(.partial(.remote, ""))) { $0.partials = [:] }
        await store.send(.event(.partial(.inPerson, "はい"))) { $0.partials = [.inPerson: "はい"] }
        await store.send(.event(.started(meta))) {
            $0.liveMeetingID = "a"
            $0.windowRequests = ["a"]
            $0.partials = [:]
        }
        await store.receive(\.meetingsLoaded)
    }

}
