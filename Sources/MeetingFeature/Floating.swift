import ComposableArchitecture
import Foundation
import MeetingDomain
import TranscriptDomain

public enum FloatingContent: Equatable, Sendable {
    case hidden
    case offer(MeetingApp)
    case recording
}

public struct FloatingState: Equatable, Sendable {
    public var collapsed = false
    public var dismissed = false
    public var whileRecording = false
    public var summoned = false

    public init(collapsed: Bool = false, dismissed: Bool = false, whileRecording: Bool = false, summoned: Bool = false) {
        self.collapsed = collapsed
        self.dismissed = dismissed
        self.whileRecording = whileRecording
        self.summoned = summoned
    }

    public var hiddenWhileRecording: Bool { dismissed || !(whileRecording || summoned) }
}

public struct LevelTrail: Equatable, Sendable {
    public static let length = 20
    public private(set) var samples: [AudioTrack: [Double]] = [:]

    public init() {}

    public mutating func append(_ track: AudioTrack, dbfs: Float) {
        var trail = samples[track] ?? []
        trail.append(MeetingDisplay.levelFraction(dbfs))
        if trail.count > Self.length { trail.removeFirst(trail.count - Self.length) }
        samples[track] = trail
    }

    public func padded(_ track: AudioTrack) -> [Double] {
        let trail = samples[track] ?? []
        return Array(repeating: 0, count: Self.length - trail.count) + trail
    }
}

public struct FloatingLine: Equatable, Sendable, Identifiable {
    public var id: String
    public var speaker: String
    public var text: String
    public var partial: Bool

    public init(id: String, speaker: String, text: String, partial: Bool) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.partial = partial
    }
}

public enum FloatingWarning: Equatable, Sendable {
    case prompt(RecordingPrompt)
    case ask(RecordingWatchdog.Reason)
    case note(String)
}

public enum FloatingSummary {
    public static let finishedLines = 2

    /// `selfName` は設定の自分の名前（マイクの行に出す）
    public static func lines(_ utterances: [Utterance], partials: [Channel: String], selfName: String = VoiceSelfNaming.name) -> [FloatingLine] {
        func name(_ label: SpeakerLabel) -> String { label.channel == .me ? selfName : label.name(.live) }
        let finished = utterances.suffix(finishedLines).map {
            FloatingLine(id: $0.id.uuidString, speaker: name($0.speaker), text: $0.text, partial: false)
        }
        let speaking = Channel.allCases.compactMap { channel -> FloatingLine? in
            guard let text = partials[channel], !text.isEmpty else { return nil }
            return FloatingLine(id: "partial-\(channel)", speaker: name(SpeakerLabel(channel: channel, number: nil)), text: text, partial: true)
        }
        return finished + speaking.prefix(1)
    }

    public static func warning(
        prompt: RecordingPrompt? = nil, ask: RecordingWatchdog.Reason?, remoteSilent: RemoteSilenceCause?, microphoneSilent: Bool,
        microphone: MicrophoneStatus?, lagging: Int, health: RecordingHealth = .good
    ) -> FloatingWarning? {
        if let prompt { return .prompt(prompt) }
        if let ask { return .ask(ask) }
        if let remoteSilent { return .note(MeetingMessages.remoteSilent(remoteSilent).text) }
        if microphoneSilent { return .note(MeetingMessages.microphoneSilent(microphone)) }
        if health.level == .bad, let line = HealthDisplay.summary(health) { return .note(line) }
        if lagging > 0 { return .note(MeetingText.recognitionLagging.text) }
        if let line = HealthDisplay.summary(health) { return .note(line) }
        return nil
    }
}

extension MeetingFeature.State {
    public var floatingContent: FloatingContent {
        switch phase {
        case .starting, .recording, .stopping:
            floating.hiddenWhileRecording && detection.prompt == nil ? .hidden : .recording
        case .idle:
            detection.offer.map(FloatingContent.offer) ?? .hidden
        }
    }

    public var recordingStartedAt: Date? {
        if case let .recording(meta) = phase { return meta.startedAt }
        return nil
    }
}

extension MeetingFeature {
    @CasePathable
    public enum FloatingAction: Sendable {
        case collapseToggled
        case dismissed
        case shown
        case whileRecordingChanged(Bool)
        case saveFailed
    }

    func floating(_ action: FloatingAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case .collapseToggled:
            state.floating.collapsed.toggle()
        case .dismissed:
            state.floating.dismissed = true
        case .shown:
            state.floating.dismissed = false
            state.floating.summoned = true
        case let .whileRecordingChanged(on):
            state.floating.whileRecording = on
            return .run { [meeting] send in
                do {
                    try await meeting.saveFloatingWhileRecording(on)
                } catch {
                    await send(.floating(.saveFailed))
                }
            }
        case .saveFailed:
            state.banner = .floatingSaveFailed
        }
        return .none
    }
}
