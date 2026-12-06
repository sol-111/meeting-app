import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

extension MeetingFeature {
    static let detectionLog = AppLog.logger("MeetingDetection")

    @CasePathable
    public enum DetectionAction: Sendable {
        case activity(Set<MeetingApp>)
        case recordTapped
        case dismissTapped
        case promptStopTapped
        case promptKeepTapped
        case endedNoAnswer
        case enabledToggled(Bool)
        case appToggled(MeetingApp, Bool)
        case saveFailed
    }

    func detection(_ action: DetectionAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .activity(apps):
            let before = state.detection.offer
            let prompt = state.detection.prompt
            state.detection.update(active: apps, busy: state.detectionBusy, recording: state.isRecording)
            if let offer = state.detection.offer, offer != before {
                Self.detectionLog.info("録音を勧めます: \(offer.rawValue, privacy: .public)")
            }
            return promptChanged(from: prompt, &state)

        case .promptStopTapped:
            guard state.isRecording, let prompt = state.detection.prompt else { return .none }
            Self.detectionLog.info("問いに答えて録音を止めます: \(String(describing: prompt), privacy: .public)")
            if case let .next(app) = prompt { state.nextMeetingApp = app }
            state.detection.endRecording()
            return .merge(.cancel(id: CancelID.endedStop), .send(.stopTapped))

        case .promptKeepTapped:
            state.detection.keepRecording()
            return .cancel(id: CancelID.endedStop)

        case .endedNoAnswer:
            guard state.isRecording, case let .ended(app) = state.detection.prompt else { return .none }
            Self.detectionLog.info("会議のアプリがマイクを使い終えたまま答えが無いので止めます: \(app.rawValue, privacy: .public)")
            state.detection.endRecording()
            state.banner = .detectionEndedStopped
            return .send(.stopTapped)

        case .recordTapped:
            guard state.detection.offer != nil, !state.soundCheck.isRunning else { return .none }
            state.detection.dismiss()
            guard !state.detectionBusy else { return .none }
            return .send(.startTapped)

        case .dismissTapped:
            state.detection.dismiss()
            return .none

        case let .enabledToggled(on):
            var settings = state.detection.settings
            settings.enabled = on
            return changeDetection(settings, &state)

        case let .appToggled(app, on):
            var settings = state.detection.settings
            if on { settings.apps.insert(app) } else { settings.apps.remove(app) }
            return changeDetection(settings, &state)

        case .saveFailed:
            state.banner = .detectionSaveFailed
            return .none
        }
    }

    private func promptChanged(from before: RecordingPrompt?, _ state: inout State) -> Effect<Action> {
        let now = state.detection.prompt
        guard now != before else { return .none }
        if let now {
            Self.detectionLog.info("録音中の問いを出します: \(String(describing: now), privacy: .public)")
            state.floating.collapsed = false
        }
        guard case .ended = now else { return .cancel(id: CancelID.endedStop) }
        return .run { [clock] send in
            try await clock.sleep(for: MeetingDetection.endedStopAfter)
            await send(.detection(.endedNoAnswer))
        }
        .cancellable(id: CancelID.endedStop, cancelInFlight: true)
    }

    func endRecordingWatch(_ state: inout State) -> Effect<Action> {
        state.detection.endRecording()
        return .cancel(id: CancelID.endedStop)
    }

    func applyDetection(_ settings: MeetingDetectionSettings, _ state: inout State) -> Effect<Action> {
        guard settings.enabled else {
            state.detection.reset(settings)
            return .cancel(id: CancelID.detection)
        }
        state.detection.settings = settings
        state.detection.settle(busy: state.detectionBusy)
        return .run { [meeting] send in
            for await apps in await meeting.meetingApps() {
                await send(.detection(.activity(apps)))
            }
        }
        .cancellable(id: CancelID.detection, cancelInFlight: true)
    }

    private func changeDetection(_ settings: MeetingDetectionSettings, _ state: inout State) -> Effect<Action> {
        .merge(
            applyDetection(settings, &state),
            .run { [meeting] send in
                do {
                    try await meeting.saveDetection(settings)
                } catch {
                    Self.detectionLog.error("自動検出の設定を保存できません: \(String(describing: type(of: error)), privacy: .public)")
                    await send(.detection(.saveFailed))
                }
            }
        )
    }
}

extension MeetingFeature.State {
    public var detectionBusy: Bool { !isIdle }
}
