import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct MeetingRoomFeatureTests {
    let lines = LineNumbering.numbered([
        Utterance(id: UUID(0), speaker: .me, start: 1, end: 2, text: "始めます"),
        Utterance(id: UUID(1), speaker: SpeakerLabel(channel: .remote, number: 1), start: 65, end: 70, text: "見積もりを出します"),
    ])

    func data() -> MeetingDetailData {
        MeetingDetailData(meetingID: "a", lines: lines, naming: .final)
    }

    @Test func 一覧から開き根拠を押すとその行に印を付け閉じられる() async {
        let data = self.data()
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { _ in data }
        }
        await store.send(.openTapped("a")) {
            $0.rooms.append(MeetingFeature.Room(id: "a"))
            $0.windowRequests.append("a")
        }
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"] = MeetingFeature.Room(data: data) }
        await store.send(.room("a", .refTapped(2))) { $0.rooms[id: "a"]?.highlighted = [2] }
        // 無い行は押しても動かない
        await store.send(.room("a", .refTapped(9)))
        await store.send(.roomClosed("a")) {
            $0.rooms = []
        }
    }

    @Test func 録音中の会議は録音中の窓を開く() async {
        var state = MeetingFeature.State()
        state.phase = .recording(MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0)))
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.openTapped("a")) { $0.windowRequests = ["a"] }
    }

    @Test func 録音を止めると開いている録音中の窓を会議の後の画面にし確定版ができたら読み直す() async {
        let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))
        let live = data()
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        state.liveMeetingID = "a"
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { _ in live }
            $0.meeting.meetings = { [] }
            $0.meeting.stop = {}
        }
        await store.send(.roomOpened("a")) { $0.rooms = [MeetingFeature.Room(id: "a")] }
        #expect(store.state.liveRoomID == "a")
        await store.send(.stopTapped) { $0.phase = .stopping }
        #expect(store.state.liveRoomID == "a")
        await store.send(.event(.stopped(.user))) { $0.phase = .idle }
        #expect(store.state.liveRoomID == nil)
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"] = MeetingFeature.Room(data: live) }
        await store.send(.finalizeUpdated(FinalizeProgress(meetingID: "a", step: .writing, state: .done))) {
            $0.finalize["a"] = FinalizeProgress(meetingID: "a", step: .writing, state: .done)
        }
        await store.receive(\.meetingsLoaded)
        await store.receive(\.detailLoaded)
    }

    @Test func 開いていない会議の確定版の失敗を知らせ開くか閉じると下げる() async {
        let meetings = ["a", "b", "c"].map { MeetingSummary(meta: MeetingMeta(id: $0, setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0)), hasAudio: false) }
        var state = MeetingFeature.State()
        state.meetings = meetings
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { meetings }
            $0.meeting.detail = { id in MeetingDetailData(meetingID: id, lines: [], naming: .final) }
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.finalizeUpdated(FinalizeProgress(meetingID: "a", step: .transcribing, state: .failed(.transcription))))
        await store.send(.finalizeUpdated(FinalizeProgress(meetingID: "b", step: .writing, state: .done)))
        await store.send(.finalizeUpdated(FinalizeProgress(meetingID: "c", step: .transcribing, state: .failed(.transcription))))
        await store.skipReceivedActions()
        #expect(store.state.ready == [ReadyNotice(meetingID: "c", kind: .finalizeFailed), ReadyNotice(meetingID: "a", kind: .finalizeFailed)])
        #expect(MeetingDisplay.ready(store.state.ready[0], meetings: meetings).hasSuffix(MeetingText.readyFinalizeFailed.text))
        #expect(HealthDisplay.menuBarSymbol(recording: false, level: .good, ready: store.state.ready) == "exclamationmark.bubble")
        #expect(HealthDisplay.menuBarSymbol(recording: false, level: .good, ready: []) == "waveform")
        #expect(HealthDisplay.menuBarSymbol(recording: true, level: .good, ready: store.state.ready) == "record.circle.fill")
        await store.send(.readyDismissed("c"))
        #expect(store.state.ready.map(\.meetingID) == ["a"])
        await store.send(.openTapped("a"))
        #expect(store.state.ready.isEmpty)
        await store.skipReceivedActions()
    }

    @Test func 開いている会議の話者に名前を付けたら会議の窓を読み直す() async throws {
        let remote = SpeakerLabel(channel: .remote, number: 1)
        let before = data()
        var named = before
        named.names = SpeakerNames([remote: "山田"])
        let after = named
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: before)]
        state.naming = MeetingFeature.Naming(meetingID: "a", samples: [], drafts: [:])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
            $0.meeting.detail = { _ in after }
            $0.meeting.setSpeakerNames = { _, _ in }
        }
        store.exhaustivity = .off
        await store.send(.namingSaved) { $0.naming = nil }
        await store.skipReceivedActions()
        #expect(store.state.rooms[id: "a"]?.data?.names == after.names)
    }

    @Test func 開いている会議を消すと閉じる() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data())]
        state.deleteCandidate = "a"
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.delete = { _ in }
            $0.meeting.meetings = { [] }
        }
        await store.send(.deleteConfirmed) {
            $0.deleteCandidate = nil
            $0.rooms = []
        }
        // 会議の窓は閉じるので、知らせは一覧の窓に出す
        await store.receive(\.deleted) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .trashed(""), place: .list)
        }
        await store.receive(\.meetingsLoaded)
    }

    @Test func ゴミ箱に入れられなければ確かめてから完全に消す() async {
        let removed = LockIsolated<String?>(nil)
        var state = MeetingFeature.State()
        state.deleteCandidate = "a"
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.delete = { _ in throw MeetingDeleteRefusal.trashUnavailable }
            $0.meeting.deletePermanently = { id in removed.setValue(id) }
            $0.meeting.meetings = { [] }
        }
        await store.send(.deleteConfirmed) { $0.deleteCandidate = nil }
        await store.receive(\.deleteNeedsPermanent) { $0.deletePermanentCandidate = "a" }
        await store.send(.deletePermanentlyCancelled) { $0.deletePermanentCandidate = nil }
        #expect(removed.value == nil)
        await store.send(.deleteNeedsPermanent("a")) { $0.deletePermanentCandidate = "a" }
        await store.send(.deletePermanentlyConfirmed) { $0.deletePermanentCandidate = nil }
        await store.receive(\.deleted) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .deletedPermanently(""), place: .list)
        }
        await store.receive(\.meetingsLoaded)
        #expect(removed.value == "a")
        await store.send(.deletePermanentlyConfirmed)
    }

    @Test func 完全に消せなければ理由を出す() async {
        struct Failed: Error {}
        var state = MeetingFeature.State()
        state.deletePermanentCandidate = "a"
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.deletePermanently = { _ in throw Failed() }
        }
        await store.send(.deletePermanentlyConfirmed) { $0.deletePermanentCandidate = nil }
        await store.receive(\.deleteFailed) { $0.banner = .deleteFailed }
    }
}
