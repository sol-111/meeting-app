import ComposableArchitecture
import DesignSystem
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct KeyboardFeatureTests {
    @Test func 失敗の文ごとに次の手を一つ出す() {
        #expect(MeetingNextStep.for(.chatFailedClaude) == .openGuide(.ask))
        #expect(MeetingNextStep.for(.failMicrophoneDenied) == .openPrivacySettings)
        #expect(MeetingNextStep.for(.diskSpaceCritical) == .openStorageSettings)
        #expect(MeetingNextStep.for(.modelsFailedNetwork) == .installModels)
        #expect(MeetingNextStep.for(.failMicrophoneUnavailable) == .soundCheck)
        #expect(MeetingNextStep.for(.namingFailed) == .openGuide(.speakers))
        #expect(MeetingNextStep.for(.tagAddFailed) == .openGuide(.meeting))
        for text in MeetingText.allCases {
            #expect(MeetingNextStep.for(text).label.text.isEmpty == false)
        }
    }

    @Test func 次の手は帯を閉じて入れ直しと確かめを始める() async {
        var state = MeetingFeature.State()
        state.banner = .modelsFailedNetwork
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.installModels = { AsyncStream { $0.finish() } }
            $0.meeting.soundCheck = { _ in nil }
        }
        store.exhaustivity = .off
        await store.send(.nextStep(.tapped(.installModels))) { $0.banner = nil }
        await store.receive(\.installModelsTapped)
        await store.send(.nextStep(.tapped(.openGuide(.ask))))
        await store.send(.nextStep(.tapped(.soundCheck)))
        await store.receive(\.soundCheck)
        await store.finish()
    }

    func summary(_ id: String, title: String, day: Int, tags: [String] = []) -> MeetingSummary {
        MeetingSummary(
            meta: MeetingMeta(
                id: id, setup: MeetingSetup(scene: .web, tags: tags), startedAt: Date(timeIntervalSince1970: Double(day) * 86400),
                endedAt: Date(timeIntervalSince1970: Double(day) * 86400 + 600), finalize: .done, title: title
            ),
            hasAudio: false
        )
    }

    @Test func 名前とタグと日付と操作で絞り会議は新しい順() {
        let meetings = [summary("a", title: "定例 ＡＢＣ", day: 1, tags: ["soxai"]), summary("b", title: "1on1", day: 3)]
        let idle = QuickOpen.Context(canStart: true, recording: false, liveRoom: false)
        let all = QuickOpen.items("", meetings: meetings, context: idle, timeZone: TimeZone(identifier: "UTC") ?? .current)
        #expect(all.compactMap { if case let .meeting(id, _, _) = $0 { id } else { nil } } == ["b", "a"])
        #expect(all.contains(.command(.start)))
        #expect(all.contains(.command(.stop)) == false)
        #expect(QuickOpen.items("abc", meetings: meetings, context: idle).map(\.id) == ["meeting:a"])
        #expect(QuickOpen.items("SOXAI", meetings: meetings, context: idle).map(\.id) == ["meeting:a"])
        #expect(QuickOpen.items("1970-01-04", meetings: meetings, context: idle, timeZone: TimeZone(identifier: "UTC") ?? .current).map(\.id) == ["meeting:b"])
        #expect(QuickOpen.items("定型", meetings: meetings, context: idle).isEmpty)
        #expect(QuickOpen.items("確かめ", meetings: meetings, context: idle).map(\.id) == ["command:soundCheck"])
        #expect(QuickOpen.items("無い言葉", meetings: meetings, context: idle).isEmpty)
        let recording = QuickOpen.Context(canStart: false, recording: true, liveRoom: true)
        let commands = QuickOpen.commands(recording)
        #expect(commands.contains(.stop) && commands.contains(.openRecording))
        #expect(commands.contains(.start) == false)
        #expect(commands.contains(.soundCheck) == false)
        let many = (0 ..< 30).map { summary("m\($0)", title: "会議", day: $0) }
        #expect(QuickOpen.items("会議", meetings: many, context: idle).count == QuickOpen.meetingLimit)
        #expect(QuickOpen.move(0, by: -1, count: 3) == 0)
        #expect(QuickOpen.move(2, by: 1, count: 3) == 2)
        #expect(QuickOpen.move(5, by: 1, count: 0) == 0)
    }

    @Test func 操作の名前と一覧の窓が要るかと今の状態からの絞り() {
        #expect(QuickOpenItem.command(.soundCheck).title == MeetingText.soundCheck.text)
        #expect(QuickOpenItem.meeting(id: "a", title: "定例", caption: "").title == "定例")
        #expect(QuickOpenCommand.allCases.filter(\.needsList) == [.soundCheck, .list])
        var state = MeetingFeature.State()
        #expect(state.quickOpenContext == QuickOpen.Context(canStart: true, recording: false, liveRoom: false))
        state.soundCheck = .running
        #expect(state.quickOpenContext.canStart == false)
        state.soundCheck = .idle
        state.phase = .recording(MeetingMeta(id: "r", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0)))
        #expect(state.quickOpenContext == QuickOpen.Context(canStart: false, recording: true, liveRoom: true))
    }

    @Test func 操作を選ぶとその操作を送る() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.soundCheck = { _ in nil }
            $0.meeting.start = { _ in throw StartFailure.microphoneDenied }
        }
        store.exhaustivity = .off
        await store.send(.quickOpen(.chosen(.command(.start))))
        await store.receive(\.startTapped)
        await store.receive(\.startFailed)
        await store.send(.quickOpen(.chosen(.command(.stop))))
        await store.receive(\.stopTapped)
        await store.send(.quickOpen(.chosen(.command(.guide))))
        await store.send(.quickOpen(.chosen(.command(.openRecording))))
        await store.send(.nextStep(.tapped(.soundCheck)))
        await store.receive(\.soundCheck)
        await store.finish()
    }

    @Test func 選んだものを開く() async {
        var state = MeetingFeature.State()
        state.phase = .recording(MeetingMeta(id: "r", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0)))
        let store = TestStore(initialState: state) {
            MeetingFeature()
        }
        store.exhaustivity = .off
        await store.send(.quickOpen(.chosen(.command(.openRecording))))
        await store.receive(\.openTapped)
        await store.send(.quickOpen(.chosen(.meeting(id: "r", title: "定例", caption: ""))))
        await store.receive(\.openTapped)
        await store.send(.quickOpen(.chosen(.command(.list))))
    }

    @Test func 二の行に見込みと待ちの件数を出す() {
        let line = MeetingDisplay.finalizeLine(state: .pending, progress: nil, hasAudio: true, audioSeconds: 57 * 60, othersWaiting: 2)
        #expect(line.estimate == String(format: MeetingText.estimateFinalize.text, 4) + "・" + String(format: MeetingText.estimateQueue.text, 2))
        let running = MeetingDisplay.finalizeLine(state: .running, progress: nil, hasAudio: true, audioSeconds: 60, othersWaiting: 2)
        #expect(running.estimate == String(format: MeetingText.estimateFinalize.text, 1))
        #expect(MeetingDisplay.finalizeLine(state: .done, progress: nil, hasAudio: true, audioSeconds: 60).estimate == nil)
        #expect(MeetingDisplay.finalizeLine(state: .pending, progress: nil, hasAudio: false, audioSeconds: 60).estimate == nil)
        #expect(MeetingDisplay.finalizeEstimate(audioSeconds: nil, othersWaiting: 0) == nil)
        #expect(MeetingDisplay.rowAction(.delete, title: "定例") == "\(MeetingText.delete.text)（定例）")
        #expect(HealthDisplay.menuBarLabel(recording: false, level: .bad) == MeetingText.title.text)
        #expect(HealthDisplay.menuBarLabel(recording: true, level: .bad).contains(MeetingText.healthBad.text))
    }
}
