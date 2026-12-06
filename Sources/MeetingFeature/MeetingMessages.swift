import MeetingDomain
import TranscriptDomain

public enum MeetingMessages {
    public static func start(_ failure: StartFailure?) -> MeetingText {
        switch failure {
        case .alreadyRecording: .failAlreadyRecording
        case .diskSpace: .failDiskSpace
        case .microphoneDenied: .failMicrophoneDenied
        case .microphoneUnavailable: .failMicrophoneUnavailable
        case .microphoneBluetoothOnly: .failMicrophoneBluetoothOnly
        case .storage: .failStorage
        case nil: .failUnknown
        }
    }

    public static func problem(_ problem: MeetingProblem) -> MeetingText {
        switch problem {
        case .writeFailed: .writeFailed
        case .recognitionFailed: .recognitionFailed
        case .remoteUnavailable: .remoteUnavailable
        case .inputRebuilt: .inputRebuilt
        case .inputLost: .inputLost
        case .remoteRebuilt: .remoteRebuilt
        case .remoteLost: .remoteLost
        case .transcriptWriteFailed: .transcriptWriteFailed
        case .translationFailed: .translationFailed
        case .diskSpaceLow(.critical): .diskSpaceCritical
        case .diskSpaceLow: .diskSpaceLow
        }
    }

    public static func remoteSilent(_ cause: RemoteSilenceCause) -> MeetingText {
        switch cause {
        case .permission: .remoteSilent
        case .deviceChanged: .remoteSilentDeviceChanged
        }
    }

    public static func stopped(_ reason: StopReason) -> MeetingText? {
        switch reason {
        case .user, .appQuit: nil
        case .noAnswer: .stoppedNoAnswer
        case .sleep: .stoppedSleep
        case .failure: .stoppedFailure
        }
    }

    public static func prompt(_ prompt: RecordingPrompt) -> String {
        let app = prompt.app
        let text: MeetingText = switch prompt {
        case .ended: app.isBrowser ? .detectionEndedBrowser : .detectionEndedMeeting
        case .next: app.isBrowser ? .detectionNextBrowser : .detectionNextMeeting
        }
        return app.displayName + text.text
    }

    public static func promptStop(_ prompt: RecordingPrompt) -> MeetingText {
        switch prompt {
        case .ended: .recordStop
        case .next: .detectionNextRecord
        }
    }

    public static func ask(_ reason: RecordingWatchdog.Reason) -> MeetingText {
        switch reason {
        case .silence: .askContinueSilence
        case .longRecording: .askContinueLong
        }
    }

    public static func scene(_ scene: MeetingScene) -> MeetingText {
        switch scene {
        case .web: .sceneWeb
        case .roomToWeb: .sceneRoomToWeb
        case .inPerson: .sceneInPerson
        }
    }

    public static func language(_ language: MeetingLanguage) -> MeetingText {
        switch language {
        case .japanese: .languageJapanese
        case .english: .languageEnglish
        }
    }

    public static func translationReadiness(_ readiness: TranslationReadiness) -> MeetingText? {
        switch readiness {
        case .installed: nil
        case .needsDownload: .translationNeedsDownload
        case .unsupported: .translationUnsupported
        }
    }

    public static func microphone(_ choice: MicrophoneChoice) -> MeetingText {
        switch choice {
        case .auto: .microphoneAuto
        case .systemDefault: .microphoneSystemDefault
        case .builtIn: .microphoneBuiltIn
        }
    }

    public static func transport(_ transport: AudioTransport) -> MeetingText {
        switch transport {
        case .builtIn: .transportBuiltIn
        case .bluetooth: .transportBluetooth
        case .bluetoothLE: .transportBluetoothLE
        case .usb: .transportUSB
        case .aggregate: .transportAggregate
        case .virtual: .transportVirtual
        case .continuity: .transportContinuity
        case .other: .transportOther
        }
    }

    public static func microphoneLine(_ status: MicrophoneStatus) -> String {
        let name = status.name.isEmpty ? MeetingText.transportOther.text : status.name
        return "\(MeetingText.microphoneInUse.text) \(name)（\(transport(status.transport).text)）"
    }

    public static func microphoneSilent(_ status: MicrophoneStatus?) -> String {
        guard let name = status?.name, !name.isEmpty else { return MeetingText.microphoneSilent.text }
        return String(format: MeetingText.microphoneSilentNamed.text, name)
    }

    public static func finalize(_ state: FinalizeState) -> MeetingText {
        switch state {
        case .pending: .finalizePending
        case .running: .finalizeRunning
        case .done: .finalizeDone
        case .failed: .finalizeFailed
        }
    }

    public static func finalizeFailure(_ failure: FinalizeFailure) -> MeetingText {
        switch failure {
        case .modelsMissing: .failureModelsMissing
        case .modelLoad: .failureModelLoad
        case .audioUnreadable: .failureAudio
        case .audioMissing: .failureAudioMissing
        case .transcription: .failureTranscription
        case .diarization: .failureDiarization
        case .write: .failureWrite
        case .cancelled: .failureCancelled
        }
    }

    public static func modelInstallFailure(_ failure: ModelInstallFailure) -> MeetingText {
        switch failure {
        case .hashMismatch: .modelsFailedHash
        case .disallowedHost: .modelsFailedHost
        case .network: .modelsFailedNetwork
        case .busy: .modelsFailedBusy
        case .other: .modelsFailedOther
        }
    }

    public static func step(_ step: FinalizeProgress.Step) -> MeetingText? {
        switch step {
        case .waiting: nil
        case .loadingModels: .stepLoadingModels
        case .detectingSpeech: .stepDetectingSpeech
        case .transcribing: .stepTranscribing
        case .diarizing: .stepDiarizing
        case .writing: .stepWriting
        }
    }

    public static func level(_ track: AudioTrack) -> MeetingText {
        switch track {
        case .mic: .levelMic
        case .remote: .levelRemote
        }
    }

    public static func channel(_ channel: MeetingChannel) -> String {
        switch channel {
        case .all: MeetingText.channelAll.text
        case .untagged: MeetingText.channelUntagged.text
        case let .tag(name): name
        }
    }

    public static func chatFailure(_ failure: ChatFailure?, stage: AdvisorStage = .chat) -> MeetingText {
        switch failure {
        case .emptyQuestion: .chatFailedEmptyQuestion
        case .notFound: .chatFailedNotFound
        case .stopping: .chatFailedStopping
        case .finalizing: .chatFailedFinalizing
        case .running: .chatFailedRunning
        case .claudeNotFound: .chatFailedClaude
        case .emptyTranscript: .chatFailedEmpty
        case .meetingBudget: .chatFailedBudget
        case .write: .chatFailedWrite
        case .interrupted: .chatFailedInterrupted
        case .stage(.budget), .stage(.maxTurns): stage == .liveChat ? .liveChatFailedLimit : .chatFailedLimit
        case .stage(.timeout): stage == .liveChat ? .liveChatFailedTimeout : .chatFailedTimeout
        case .stage(.unreadableReply): .chatFailedReply
        case .stage, nil: .chatFailedStage
        }
    }

    public static func candidatesFailure(_ failure: ChatFailure?) -> MeetingText {
        switch failure {
        case .claudeNotFound: .candidatesFailedClaude
        case .meetingBudget: .candidatesFailedBudget
        case .emptyTranscript: .candidatesFailedEmpty
        case .stopping, .finalizing: .candidatesFailedBusy
        case .running: .candidatesFailedRunning
        case .notFound: .chatFailedNotFound
        case .stage(.budget), .stage(.maxTurns): .candidatesFailedLimit
        case .stage(.timeout): .candidatesFailedTimeout
        case .emptyQuestion, .write, .interrupted, .stage, nil: .candidatesFailed
        }
    }

    public static func text(_ key: MeetingText) -> String {
        switch key {
        case .candidatesFailedTimeout: String(format: key.text, duration(.glossaryCandidates))
        case .chatFailedTimeout: String(format: key.text, duration(.chat))
        case .liveChatFailedTimeout: String(format: key.text, duration(.liveChat))
        default: key.text
        }
    }

    static func duration(_ stage: AdvisorStage) -> String {
        let seconds = Int(stage.spec.timeoutSeconds)
        return seconds % 60 == 0 ? "\(seconds / 60) 分" : "\(seconds) 秒"
    }

    public static func chatPreset(_ preset: ChatPreset) -> MeetingText {
        switch preset {
        case .currentTopic: .chatPresetCurrentTopic
        case .decidedSoFar: .chatPresetDecided
        case .decided: .chatPresetDecisions
        case .whoDoesWhat: .chatPresetWhoDoesWhat
        case .recentGist: .chatPresetRecentGist
        case .beforeNext: .chatPresetBeforeNext
        case .openQuestions: .chatPresetOpenQuestions
        }
    }

    public static func searchPeriod(_ period: SearchPeriod) -> MeetingText {
        switch period {
        case .all: .searchPeriodAll
        case .week: .searchPeriodWeek
        case .month: .searchPeriodMonth
        case .quarter: .searchPeriodQuarter
        case .year: .searchPeriodYear
        }
    }

}
