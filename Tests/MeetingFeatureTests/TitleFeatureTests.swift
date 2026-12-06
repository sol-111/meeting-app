import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct TitleFeatureTests {
    let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))

    @Test func 開始の欄の会議名を録音を始めた会議に書き次の会議のために空にする() async {
        let saved = LockIsolated<[(String, String?)]>([])
        var named = meta
        named.title = "A 社定例"
        let after = named
        var state = MeetingFeature.State()
        state.phase = .starting
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
            $0.meeting.setTitle = { id, title in
                saved.withValue { $0.append((id, title)) }
                return after
            }
        }
        await store.send(.title(.setupChanged(" A 社定例 "))) { $0.titleText = " A 社定例 " }
        await store.send(.event(.started(meta))) {
            $0.phase = .recording(self.meta)
            $0.liveMeetingID = "a"
            $0.windowRequests = ["a"]
            $0.titleText = ""
        }
        await store.receive(\.meetingsLoaded)
        await store.receive(\.title.saved) { $0.phase = .recording(after) }
        #expect(saved.value.map(\.0) == ["a"])
        #expect(saved.value.map(\.1) == ["A 社定例"])
        #expect(MeetingDisplay.title("a", meetings: [], recording: store.state.recordingMeta) == "A 社定例")
    }

    @Test func 会議の窓で名前を直すと一覧に出し変わらなければ書かず失敗は知らせる() async {
        var named = meta
        named.title = "振り返り"
        let after = named
        let fail = LockIsolated(false)
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: meta, hasAudio: false, minutesTitle: "予算")]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.setTitle = { _, _ in
                if fail.value { throw CancellationError() }
                return after
            }
        }
        #expect(MeetingDisplay.title("a", meetings: store.state.meetings) == "予算")
        await store.send(.title(.submitted(meetingID: "a", " ")))
        await store.send(.title(.submitted(meetingID: "a", "振り返り")))
        await store.receive(\.title.saved) { $0.meetings[0].meta.title = "振り返り" }
        #expect(MeetingDisplay.title("a", meetings: store.state.meetings) == "振り返り")
        await store.send(.title(.submitted(meetingID: "a", "振り返り ")))
        fail.setValue(true)
        await store.send(.title(.submitted(meetingID: "a", "")))
        await store.receive(\.title.failed) { $0.banner = .titleSaveFailed }
        await store.send(.title(.submitted(meetingID: "z", "x")))
    }
}
