import ComposableArchitecture
import DesignSystem
import Foundation
import MeetingDomain

public enum MeetingNextStep: Equatable, Sendable {
    case openPrivacySettings
    case openStorageSettings
    case installModels
    case soundCheck
    case openGuide(GuideTopic)

    public var label: MeetingText {
        switch self {
        case .openPrivacySettings: .nextStepPrivacy
        case .openStorageSettings: .nextStepStorage
        case .installModels: .nextStepInstallModels
        case .soundCheck: .soundCheck
        case .openGuide: .nextStepGuide
        }
    }

    public static func `for`(_ banner: MeetingText) -> MeetingNextStep {
        switch banner {
        case .chatFailedClaude:
            .openGuide(.ask)
        case .failMicrophoneDenied, .remoteSilent:
            .openPrivacySettings
        case .failDiskSpace, .diskSpaceLow, .diskSpaceCritical:
            .openStorageSettings
        case .modelsFailedHash, .modelsFailedHost, .modelsFailedNetwork, .modelsFailedBusy, .modelsFailedOther:
            .installModels
        case .failMicrophoneUnavailable, .failMicrophoneBluetoothOnly, .failUnknown, .remoteUnavailable, .inputLost, .remoteLost:
            .soundCheck
        case .glossaryLoadFailed, .glossarySaveFailed:
            .openGuide(.glossary)
        case .namingFailed, .transcriptEditBusy, .transcriptEditNotFound, .transcriptEditUnreadable, .transcriptEditEmpty, .transcriptEditTooLong,
             .transcriptEditSpeaker, .transcriptEditFailed:
            .openGuide(.speakers)
        default:
            .openGuide(.meeting)
        }
    }
}

extension MeetingFeature {
    @CasePathable
    public enum NextStepAction: Sendable {
        case tapped(MeetingNextStep)
    }

    func nextStep(_ action: NextStepAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .tapped(step):
            state.banner = nil
            switch step {
            case .installModels:
                return .send(.installModelsTapped)
            case .soundCheck:
                return .send(.soundCheck(.tapped))
            case .openPrivacySettings, .openStorageSettings, .openGuide:
                return .none
            }
        }
    }
}

extension MeetingFeature.State {
    public var quickOpenContext: QuickOpen.Context {
        QuickOpen.Context(
            canStart: isIdle && !soundCheck.isRunning, recording: isRecording, liveRoom: liveRoomID != nil
        )
    }
}

extension MeetingFeature {
    @CasePathable
    public enum QuickOpenAction: Sendable {
        case chosen(QuickOpenItem)
    }

    func quickOpen(_ action: QuickOpenAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .chosen(.meeting(id, _, _)):
            return .send(.openTapped(id))
        case let .chosen(.command(command)):
            switch command {
            case .start: return .send(.startTapped)
            case .stop: return .send(.stopTapped)
            case .openRecording:
                guard let id = state.liveRoomID else { return .none }
                return .send(.openTapped(id))
            case .soundCheck: return .send(.soundCheck(.tapped))
            case .list, .guide: return .none
            }
        }
    }
}
