import ComposableArchitecture
import Foundation
import MeetingDomain

public enum SoundCheckState: Equatable, Sendable {
    case idle
    case running
    case done(SoundCheck.Report)
    /// 録音・取り込みの途中などで確かめられなかった
    case unavailable

    public var isRunning: Bool { self == .running }

    public var report: SoundCheck.Report? {
        if case let .done(report) = self { return report }
        return nil
    }
}

extension MeetingFeature {
    @CasePathable
    public enum SoundCheckAction: Sendable {
        case tapped
        case finished(SoundCheck.Report?)
        case dismissed
    }

    func soundCheck(_ action: SoundCheckAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case .tapped:
            guard state.isIdle, !state.soundCheck.isRunning else { return .none }
            state.soundCheck = .running
            let setup = state.setup
            return .run { [meeting] send in
                await send(.soundCheck(.finished(await meeting.soundCheck(setup))))
            }
        case let .finished(report):
            state.soundCheck = report.map(SoundCheckState.done) ?? .unavailable
        case .dismissed:
            state.soundCheck = .idle
        }
        return .none
    }
}

public enum SoundCheckDisplay {
    public static func line(_ item: SoundCheck.Item) -> String {
        switch item.finding {
        case let .microphoneOpened(status, rate):
            let name = status.map { MeetingMessages.microphoneLine($0) } ?? MeetingText.soundCheckMicrophone.text
            return "\(name)・\(hertz(rate))"
        case let .microphoneFailed(failure):
            return MeetingMessages.start(failure).text
        case let .microphoneFrames(ratio):
            return String(format: MeetingText.soundCheckMicrophoneFrames.text, ratioText(ratio))
        case .microphoneQuiet:
            return MeetingText.soundCheckMicrophoneQuiet.text
        case let .remoteOpened(rate):
            return "\(MeetingText.soundCheckRemote.text)・\(hertz(rate))"
        case .remoteFailed:
            return MeetingText.remoteUnavailable.text
        case let .remoteFrames(ratio):
            return String(format: MeetingText.soundCheckRemoteFrames.text, ratioText(ratio))
        case .outputHFP:
            return MeetingText.soundCheckOutputHFP.text
        case let .disk(free):
            guard let free else { return MeetingText.soundCheckDiskUnknown.text }
            return String(format: MeetingText.soundCheckDisk.text, ByteCountFormatter.string(fromByteCount: free, countStyle: .file))
        case .claudeMissing:
            return MeetingText.soundCheckClaudeMissing.text
        case .modelsMissing:
            return MeetingText.soundCheckModelsMissing.text
        }
    }

    public static func summary(_ state: SoundCheckState) -> String? {
        switch state {
        case .idle: nil
        case .running: MeetingText.soundCheckRunning.text
        case .unavailable: MeetingText.soundCheckUnavailable.text
        case let .done(report):
            report.worst.map { "\(MeetingText.soundCheckAttention.text)\(line($0))" } ?? MeetingText.soundCheckPassed.text
        }
    }

    public static func symbol(_ result: SoundCheck.Result) -> String {
        switch result {
        case .pass: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.octagon.fill"
        }
    }

    static func hertz(_ rate: Double) -> String {
        rate >= 1000 ? String(format: "%g kHz", (rate / 100).rounded() / 10) : String(format: "%.0f Hz", rate)
    }

    static func ratioText(_ ratio: Double) -> String {
        String(format: "%.2f", ratio)
    }
}
