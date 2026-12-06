import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct HealthFeatureTests {
    let bad = RecordingHealth(level: .bad, issues: [.init(.frameRate(.remote, ratio: 0.33), .bad)])

    @Test func 録れているかの印は変わったときだけ持ち止めたら緑に戻す() async {
        let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
            $0.meeting.detail = { MeetingDetailData(meetingID: $0, lines: [], naming: .final) }
        }
        store.exhaustivity = .off
        await store.send(.event(.health(bad))) { $0.health = self.bad }
        await store.send(.event(.health(bad)))
        await store.send(.event(.stopped(.user))) {
            $0.phase = .idle
            $0.health = .good
        }
    }

    @Test func 理由の文と浮いた窓とメニューバーの印() {
        #expect(HealthDisplay.summary(.good) == nil)
        #expect(HealthDisplay.summary(bad) == String(format: MeetingText.healthFrameRate.text, MeetingText.levelRemote.text, "0.33"))
        let filled = RecordingHealth.Finding(.silenceFilled(.mic, ratio: 0.666), .bad)
        #expect(HealthDisplay.line(filled).contains("67%"))
        #expect(HealthDisplay.line(.init(.noTranscript(.remote, voicedSeconds: 41.6), .bad)) == String(format: MeetingText.healthNoTranscript.text, MeetingText.levelRemote.text, "42"))
        #expect(HealthLevel.allCases.map(HealthDisplay.label) == [.healthGood, .healthCaution, .healthBad])
        #expect(HealthDisplay.menuBarSymbol(recording: false, level: .bad) == "waveform")
        #expect(HealthDisplay.menuBarSymbol(recording: true, level: .good) == "record.circle.fill")
        #expect(HealthDisplay.menuBarSymbol(recording: true, level: .caution) == "exclamationmark.triangle.fill")
        #expect(HealthDisplay.menuBarSymbol(recording: true, level: .bad) == "exclamationmark.octagon.fill")
        let caution = RecordingHealth(level: .caution, issues: [.init(.fileBehind(.mic, seconds: 6), .caution)])
        #expect(FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 0, health: bad) == .note(HealthDisplay.line(bad.issues[0])))
        #expect(FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 2, health: bad) == .note(HealthDisplay.line(bad.issues[0])))
        #expect(FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 2, health: caution) == .note(MeetingText.recognitionLagging.text))
        #expect(FloatingSummary.warning(ask: nil, remoteSilent: nil, microphoneSilent: false, microphone: nil, lagging: 0, health: caution) == .note(HealthDisplay.line(caution.issues[0])))
    }
}
