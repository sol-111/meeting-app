import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private struct Broken: Error {}

@MainActor
@Suite struct VoiceFeatureTests {
    nonisolated static let date = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let learned = VoiceStatus(enabled: true, meetings: 2, seconds: 45, updatedAt: date)

    @Test func 開くと覚えた声のようすを読む() async {
        let store = TestStore(initialState: VoiceFeature.State()) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.voiceStatus = { Self.learned }
        }
        await store.send(.task)
        await store.receive(\.statusLoaded) { $0.status = Self.learned }
    }

    @Test func 自分の声を覚える間は進みを出し済めば知らせる() async {
        let store = TestStore(initialState: VoiceFeature.State()) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.enrollVoice = {
                AsyncStream { c in
                    c.yield(.progress(0.5))
                    c.yield(.finished(.success(Self.learned)))
                    c.finish()
                }
            }
        }
        await store.send(.enrollTapped) { $0.enrolling = true }
        await store.receive(\.enroll) { $0.progress = 0.5 }
        await store.receive(\.enroll) {
            $0.enrolling = false
            $0.progress = 0
            $0.status = Self.learned
            $0.notice = .learned
        }
        // 覚えている間は押し直しても始め直さない
        var busy = VoiceFeature.State()
        busy.enrolling = true
        let again = TestStore(initialState: busy) { VoiceFeature() }
        await again.send(.enrollTapped)
    }

    @Test func 覚えられなければ理由を出す() async {
        let store = TestStore(initialState: VoiceFeature.State(notice: .cleared)) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.enrollVoice = { AsyncStream { c in c.yield(.finished(.failure(.tooQuiet))); c.finish() } }
        }
        await store.send(.enrollTapped) {
            $0.enrolling = true
            $0.notice = nil
        }
        await store.receive(\.enroll) {
            $0.enrolling = false
            $0.notice = .failed(.tooQuiet)
        }
        #expect(VoiceSettingsSection.isFailure(.failed(.tooQuiet)))
        #expect(VoiceSettingsSection.text(.failed(.busy)) == MeetingText.voiceEnrollBusy.text)
    }

    @Test func 覚えた声は確かめてから消す() async {
        let store = TestStore(initialState: VoiceFeature.State(status: Self.learned)) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.clearVoice = { VoiceStatus(enabled: true) }
        }
        await store.send(.clearTapped) { $0.confirmingClear = true }
        await store.send(.clearCancelled) { $0.confirmingClear = false }
        await store.send(.clearTapped) { $0.confirmingClear = true }
        await store.send(.clearConfirmed) { $0.confirmingClear = false }
        await store.receive(\.cleared) {
            $0.status = VoiceStatus(enabled: true)
            $0.notice = .cleared
        }
    }

    @Test func 見分けるかを切り替えて書く() async {
        let store = TestStore(initialState: VoiceFeature.State(status: Self.learned)) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.setVoiceMatching = { on in VoiceStatus(enabled: on, meetings: 2, seconds: 45, updatedAt: Self.date) }
        }
        await store.send(.enabledChanged(false)) { $0.status.enabled = false }
        await store.receive(\.saved)
        let failing = TestStore(initialState: VoiceFeature.State()) {
            VoiceFeature()
        } withDependencies: {
            $0.meeting.setVoiceMatching = { _ in throw Broken() }
        }
        await failing.send(.enabledChanged(false)) { $0.status.enabled = false }
        await failing.receive(\.saved) { $0.notice = .writeFailed }
    }

    @Test func 自分ではないで自動の自分だけを外す() async {
        let p1 = SpeakerLabel(channel: .inPerson, number: 1), p2 = SpeakerLabel(channel: .inPerson, number: 2)
        var meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .inPerson), startedAt: Self.date, finalize: .done)
        meta.speakerNames = SpeakerNames([p1: "自分", p2: "佐藤"])
        meta.voiceSelf = p1
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: meta, hasAudio: false)]
        let saved = LockIsolated<SpeakerNames?>(nil)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.setSpeakerNames = { _, names in saved.setValue(names) }
            $0.meeting.meetings = { [] }
        }
        await store.send(.notSelfTapped("a"))
        await store.receive(\.notSelfSaved) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .notSelf, place: .room("a"))
        }
        await store.receive(\.meetingsLoaded) { $0.meetings = [] }
        #expect(saved.value == SpeakerNames([p2: "佐藤"]))
        #expect(MeetingMessages.toast(.notSelf) == MeetingText.toastNotSelf.text)
        // 自動の自分が無ければ何もしない
        await store.send(.notSelfTapped("a"))
    }
}
