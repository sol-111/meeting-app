import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct DetectionFeatureTests {
    let meta = MeetingMeta(id: "2026-12-02_100000", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))

    func offered(_ app: MeetingApp, active: Set<MeetingApp>? = nil) -> MeetingDetection {
        var detection = MeetingDetection()
        detection.update(active: active ?? [app], busy: false)
        return detection
    }

    final class Feeds: Sendable {
        let current = LockIsolated<AsyncStream<Set<MeetingApp>>.Continuation?>(nil)
        let opened = LockIsolated(0)

        func make() -> AsyncStream<Set<MeetingApp>> {
            let (stream, continuation) = AsyncStream.makeStream(of: Set<MeetingApp>.self)
            current.setValue(continuation)
            opened.withValue { $0 += 1 }
            return stream
        }

        func yield(_ apps: Set<MeetingApp>) { current.value?.yield(apps) }
        func finish() { current.value?.finish() }
    }

    @Test func 開始の選択を読んだら監視を始め会議のアプリがマイクを使い始めたら勧める() async {
        let feed = Feeds()
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetingApps = { feed.make() }
        }
        await store.send(.preferencesLoaded(MeetingPreferences()))
        feed.yield([])
        await store.receive(\.detection.activity)
        feed.yield([.teams])
        await store.receive(\.detection.activity) { $0.detection = self.offered(.teams) }
        await store.send(.detection(.dismissTapped)) { $0.detection.dismiss() }
        feed.yield([.teams])
        await store.receive(\.detection.activity)
        feed.finish()
        await store.finish()
    }

    @Test func 録音するを押すと開始の欄の選択で録音を始める() async {
        let started = LockIsolated<[MeetingSetup]>([])
        var state = MeetingFeature.State()
        state.customTags = ["acme"]
        state.tags = ["acme"]
        state.detection = offered(.zoom)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { setup in
                started.withValue { $0.append(setup) }
                return AsyncStream { $0.finish() }
            }
            $0.meeting.meetings = { [] }
        }
        await store.send(.detection(.recordTapped)) { $0.detection.dismiss() }
        await store.receive(\.startTapped) { $0.phase = .starting }
        await store.receive(\.streamEnded) { $0.phase = .idle }
        await store.receive(\.meetingsLoaded)
        #expect(started.value.map(\.tags) == [["acme"]])
    }

    @Test func 録音中は勧めず録音を始めたら出している知らせを引っ込める() async {
        var recording = MeetingFeature.State()
        recording.phase = .recording(meta)
        let store = TestStore(initialState: recording) {
            MeetingFeature()
        }
        await store.send(.detection(.activity([.teams]))) { $0.detection.update(active: [.teams], busy: true, recording: true) }
        #expect(store.state.detection.offer == nil)

        var idle = MeetingFeature.State()
        idle.detection = offered(.teams)
        let (events, _) = AsyncStream.makeStream(of: MeetingEvent.self)
        let starting = TestStore(initialState: idle) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { _ in events }
        }
        await starting.send(.startTapped) {
            $0.phase = .starting
            $0.detection.settle(busy: true)
        }
        #expect(starting.state.detection.offer == nil)
        await starting.skipInFlightEffects()
    }

    @Test func 録音するは録音中なら何もしない() async {
        var state = MeetingFeature.State()
        state.detection = offered(.teams)
        state.phase = .stopping
        let store = TestStore(initialState: state) {
            MeetingFeature()
        }
        await store.send(.detection(.recordTapped)) { $0.detection.dismiss() }
        await store.send(.detection(.recordTapped))
    }

    @Test func 切にすると監視をやめ設定を残す() async {
        let saved = LockIsolated<[MeetingDetectionSettings]>([])
        let feed = Feeds()
        var state = MeetingFeature.State()
        state.detection = offered(.teams)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.saveDetection = { settings in saved.withValue { $0.append(settings) } }
            $0.meeting.meetingApps = { feed.make() }
        }
        let off = MeetingDetectionSettings(enabled: false)
        await store.send(.detection(.enabledToggled(false))) { $0.detection = MeetingDetection(settings: off) }
        await store.send(.detection(.enabledToggled(true))) { $0.detection = MeetingDetection() }
        let noTeams = MeetingDetectionSettings(apps: Set(MeetingApp.allCases).subtracting([.teams]))
        await store.send(.detection(.appToggled(.teams, false))) { $0.detection.settings = noTeams }
        feed.yield([.teams])
        await store.receive(\.detection.activity) { $0.detection.update(active: [.teams], busy: false) }
        #expect(store.state.detection.offer == nil)
        await store.send(.detection(.appToggled(.teams, true))) {
            $0.detection.settings = MeetingDetectionSettings()
            $0.detection.settle(busy: false)
        }
        #expect(store.state.detection.offer == .teams)
        #expect(saved.value == [off, MeetingDetectionSettings(), noTeams, MeetingDetectionSettings()])
        #expect(feed.opened.value == 3)
        feed.finish()
        await store.finish()
    }

    @Test func 設定を残せなければバナーに出す() async {
        struct Broken: Error {}
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.saveDetection = { _ in throw Broken() }
        }
        await store.send(.detection(.enabledToggled(false))) { $0.detection = MeetingDetection(settings: MeetingDetectionSettings(enabled: false)) }
        await store.receive(\.detection.saveFailed) { $0.banner = .detectionSaveFailed }
    }

    @Test func ブラウザは会議と言い切らない() {
        #expect(MeetingOfferView.message(.teams) == "Teams" + MeetingText.detectionOfferMeeting.text)
        #expect(MeetingOfferView.message(.chrome) == "Chrome" + MeetingText.detectionOfferBrowser.text)
    }

    func recording(_ apps: Set<MeetingApp>) -> MeetingFeature.State {
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        state.detection.update(active: apps, busy: true)
        state.detection.beginRecording()
        return state
    }

    @Test func 会議のアプリがマイクを使い終えて答えが無ければ止める() async {
        let clock = TestClock()
        let stopped = LockIsolated(0)
        var state = recording([.teams])
        state.floating.collapsed = true
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.meeting.stop = { stopped.withValue { $0 += 1 } }
        }
        await store.send(.detection(.activity([]))) {
            $0.detection.update(active: [], busy: true, recording: true)
            $0.floating.collapsed = false
        }
        #expect(store.state.detection.prompt == .ended(.teams))
        #expect(store.state.floatingContent == .recording)
        await clock.advance(by: MeetingDetection.endedStopAfter)
        await store.receive(\.detection.endedNoAnswer) {
            $0.detection.endRecording()
            $0.banner = .detectionEndedStopped
        }
        await store.receive(\.stopTapped) { $0.phase = .stopping }
        await store.finish()
        #expect(stopped.value == 1)
    }

    @Test func 続けるを押せば止めずマイクが戻れば問いを下げる() async {
        let clock = TestClock()
        let store = TestStore(initialState: recording([.zoom])) {
            MeetingFeature()
        } withDependencies: {
            $0.continuousClock = clock
        }
        await store.send(.detection(.activity([]))) { $0.detection.update(active: [], busy: true, recording: true) }
        await store.send(.detection(.activity([.zoom]))) { $0.detection.update(active: [.zoom], busy: true, recording: true) }
        #expect(store.state.detection.prompt == nil)
        await store.send(.detection(.activity([]))) { $0.detection.update(active: [], busy: true, recording: true) }
        await store.send(.detection(.promptKeepTapped)) { $0.detection.keepRecording() }
        await clock.advance(by: MeetingDetection.endedStopAfter)
        #expect(store.state.isRecording)
    }

    @Test func 次の会議を録るといまの録音を止めて同じ選択で録り直す() async {
        let started = LockIsolated<[MeetingSetup]>([])
        var state = recording([.teams])
        state.tags = ["acme"]
        state.customTags = ["acme"]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.stop = {}
            $0.meeting.meetings = { [] }
            $0.meeting.start = { setup in
                started.withValue { $0.append(setup) }
                return AsyncStream { $0.finish() }
            }
        }
        await store.send(.detection(.activity([.teams, .zoom]))) { $0.detection.update(active: [.teams, .zoom], busy: true, recording: true) }
        #expect(store.state.detection.prompt == .next(.zoom))
        await store.send(.detection(.promptStopTapped)) {
            $0.nextMeetingApp = .zoom
            $0.detection.endRecording()
        }
        await store.receive(\.stopTapped) { $0.phase = .stopping }
        await store.send(.streamEnded) { $0.phase = .idle }
        await store.receive(\.startTapped) {
            $0.phase = .starting
            $0.nextMeetingApp = nil
            $0.detection.settle(busy: true)
        }
        await store.receive(\.meetingsLoaded)
        await store.receive(\.streamEnded) { $0.phase = .idle }
        await store.receive(\.meetingsLoaded)
        #expect(started.value.map(\.tags) == [["acme"]])
        #expect(started.value.map(\.app) == [.zoom])
    }

    @Test func 問いへの答えは録音中でなければ何もしない() async {
        var state = recording([.teams])
        state.detection.update(active: [], busy: true, recording: true)
        state.phase = .stopping
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.detection(.promptStopTapped))
        await store.send(.detection(.endedNoAnswer))
    }

    @Test func 問いの文はブラウザなら言い切らず止めるボタンは問いの種類で変わる() {
        #expect(MeetingMessages.prompt(.ended(.teams)) == "Teams" + MeetingText.detectionEndedMeeting.text)
        #expect(MeetingMessages.prompt(.ended(.chrome)) == "Chrome" + MeetingText.detectionEndedBrowser.text)
        #expect(MeetingMessages.prompt(.next(.zoom)) == "Zoom" + MeetingText.detectionNextMeeting.text)
        #expect(MeetingMessages.prompt(.next(.arc)) == MeetingApp.arc.displayName + MeetingText.detectionNextBrowser.text)
        #expect(MeetingMessages.promptStop(.ended(.teams)) == .recordStop)
        #expect(MeetingMessages.promptStop(.next(.teams)) == .detectionNextRecord)
    }
}
