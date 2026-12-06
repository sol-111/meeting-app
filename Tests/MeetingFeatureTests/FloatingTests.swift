import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct FloatingTests {
    let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))

    @Test func 既定では録音中に出さず呼べば出し次の録音では設定に戻す() async {
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        #expect(state.floatingContent == .hidden)
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.floating(.shown)) { $0.floating.summoned = true }
        #expect(store.state.floatingContent == .recording)
        await store.send(.floating(.dismissed)) { $0.floating.dismissed = true }
        #expect(store.state.floatingContent == .hidden)
    }

    @Test func 録音中に出す設定は保存し失敗したら知らせる() async throws {
        struct Failed: Error {}
        let saved = LockIsolated<[Bool]>([])
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.saveFloatingWhileRecording = { on in
                saved.withValue { $0.append(on) }
                if !on { throw Failed() }
            }
        }
        await store.send(.floating(.whileRecordingChanged(true))) { $0.floating.whileRecording = true }
        await store.send(.floating(.whileRecordingChanged(false))) { $0.floating.whileRecording = false }
        await store.receive(\.floating.saveFailed) { $0.banner = .floatingSaveFailed }
        #expect(saved.value == [true, false])
        let old = try JSONDecoder().decode(MeetingPreferences.self, from: Data(#"{"translate":true}"#.utf8))
        #expect(old.floatingWhileRecording == false)
        let on = MeetingPreferences(floatingWhileRecording: true)
        #expect(try JSONDecoder().decode(MeetingPreferences.self, from: MeetingPreferences.encode(on)) == on)
    }

    @Test func 録音の前後と録音中は録音を出し隠しても次の録音で出す() async {
        var state = MeetingFeature.State()
        state.floating.whileRecording = true
        #expect(state.floatingContent == .hidden)
        state.phase = .recording(meta)
        #expect(state.floatingContent == .recording)
        state.phase = .stopping
        #expect(state.floatingContent == .recording)
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.floating(.dismissed)) { $0.floating.dismissed = true }
        #expect(store.state.floatingContent == .hidden)
        await store.send(.floating(.shown)) {
            $0.floating.dismissed = false
            $0.floating.summoned = true
        }
        await store.send(.floating(.collapseToggled)) { $0.floating.collapsed = true }

        var idle = MeetingFeature.State()
        idle.floating.whileRecording = true
        idle.floating.dismissed = true
        idle.floating.summoned = true
        let next = TestStore(initialState: idle) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { _ in AsyncStream { $0.finish() } }
            $0.meeting.meetings = { [] }
        }
        await next.send(.startTapped) {
            $0.phase = .starting
            $0.floating.dismissed = false
            $0.floating.summoned = false
        }
        #expect(next.state.floatingContent == .recording)
        await next.receive(\.streamEnded) { $0.phase = .idle }
        await next.receive(\.meetingsLoaded)
    }

    @Test func 録音していないときは会議のアプリの勧めを出す() {
        var state = MeetingFeature.State()
        state.detection.update(active: [.teams], busy: false)
        #expect(state.floatingContent == .offer(.teams))
        state.phase = .recording(meta)
        state.floating.whileRecording = true
        #expect(state.floatingContent == .recording)
    }

    @Test func 波形は決まった数だけ新しい順に残し足りない分は0で埋める() {
        var trail = LevelTrail()
        #expect(trail.padded(.mic) == Array(repeating: 0, count: LevelTrail.length))
        trail.append(.mic, dbfs: 0)
        trail.append(.mic, dbfs: MeetingDisplay.levelFloorDBFS / 2)
        #expect(Array(trail.padded(.mic).suffix(2)) == [1, 0.5])
        #expect(trail.padded(.mic).count == LevelTrail.length)
        for _ in 0..<(LevelTrail.length + 5) { trail.append(.remote, dbfs: -60) }
        #expect(trail.samples[.remote]?.count == LevelTrail.length)
        #expect(trail.samples[.mic]?.count == 2)
    }

    @Test func 直近の確定した発言を2つと話している途中を1つ出す() {
        let utterances = (0..<4).map { Utterance(id: UUID($0), speaker: .me, start: Double($0), end: Double($0) + 1, text: "発言\($0)") }
        let lines = FloatingSummary.lines(utterances, partials: [.remote: "話している", .me: "自分も"])
        #expect(lines.map(\.text) == ["発言2", "発言3", "自分も"])
        #expect(lines.map(\.partial) == [false, false, true])
        #expect(FloatingSummary.lines([], partials: [.remote: ""]).isEmpty)
    }

    @Test func 警告は録音を続けるかの問いを先に出し次に音の問題を1つ出す() {
        #expect(FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 0) == nil)
        #expect(FloatingSummary.warning(ask: .silence, remoteSilent: .permission, microphoneSilent: true, microphone: nil, lagging: 3) == .ask(.silence))
        #expect(
            FloatingSummary.warning(ask: nil, remoteSilent: .permission, microphoneSilent: true, microphone: nil, lagging: 3)
                == .note(MeetingMessages.remoteSilent(.permission).text)
        )
        #expect(
            FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 2)
                == .note(MeetingText.recognitionLagging.text)
        )
    }

    @Test func 経過は1時間までは分と秒で以降は時を足す() {
        #expect(MeetingDisplay.elapsed(0) == "00:00")
        #expect(MeetingDisplay.elapsed(-5) == "00:00")
        #expect(MeetingDisplay.elapsed(23 * 60 + 41.9) == "23:41")
        #expect(MeetingDisplay.elapsed(3600 + 2 * 60 + 3) == "1:02:03")
    }
}
