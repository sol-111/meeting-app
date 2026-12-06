import Foundation

/// 会議の前に、本番と同じ開き方で数秒開いて録れるかを確かめる（docs/decisions/2026-12-04_meeting-recording-safety.md「3. 会議の前に音を確かめる」）
public enum SoundCheck {
    public static let seconds: TimeInterval = 5
    /// 声を出したとみなす大きさ（録音中の見張りと同じ）
    public static let voiceDBFS: Float = -50

    public enum Result: Int, Comparable, Equatable, Sendable {
        case pass
        case warn
        case fail

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// 開いた経路で数えたもの
    public struct Track: Equatable, Sendable {
        public var frames: Int
        public var sampleRate: Double
        public var peakDBFS: Float?

        public init(frames: Int, sampleRate: Double, peakDBFS: Float?) {
            self.frames = frames
            self.sampleRate = sampleRate
            self.peakDBFS = peakDBFS
        }

        public func ratio(over seconds: TimeInterval) -> Double {
            guard sampleRate > 0, seconds > 0 else { return 0 }
            return Double(frames) / sampleRate / seconds
        }
    }

    public enum MicrophoneOutcome: Equatable, Sendable {
        case opened(Track, MicrophoneStatus?)
        case failed(StartFailure)
    }

    public enum RemoteOutcome: Equatable, Sendable {
        case opened(Track)
        case failed
        /// 場面が対面なので相手の音は開かない
        case notNeeded
    }

    public struct Facts: Equatable, Sendable {
        public var seconds: TimeInterval
        public var microphone: MicrophoneOutcome
        public var remote: RemoteOutcome
        public var outputLooksHFP: Bool
        public var freeBytes: Int64?
        public var claudeFound: Bool
        public var modelsReady: Bool

        public init(
            seconds: TimeInterval, microphone: MicrophoneOutcome, remote: RemoteOutcome, outputLooksHFP: Bool,
            freeBytes: Int64?, claudeFound: Bool, modelsReady: Bool
        ) {
            self.seconds = seconds
            self.microphone = microphone
            self.remote = remote
            self.outputLooksHFP = outputLooksHFP
            self.freeBytes = freeBytes
            self.claudeFound = claudeFound
            self.modelsReady = modelsReady
        }
    }

    public enum Finding: Equatable, Sendable {
        case microphoneOpened(MicrophoneStatus?, sampleRate: Double)
        case microphoneFailed(StartFailure)
        case microphoneFrames(ratio: Double)
        case microphoneQuiet
        case remoteOpened(sampleRate: Double)
        case remoteFailed
        case remoteFrames(ratio: Double)
        case outputHFP
        case disk(Int64?)
        case claudeMissing
        case modelsMissing
    }

    public struct Item: Equatable, Sendable {
        public var finding: Finding
        public var result: Result

        public init(_ finding: Finding, _ result: Result) {
            self.finding = finding
            self.result = result
        }
    }

    public struct Report: Equatable, Sendable {
        public var items: [Item]

        public init(items: [Item]) {
            self.items = items
        }

        public var result: Result { items.map(\.result).max() ?? .pass }
        /// いちばん悪い項目（合格なら nil）
        public var worst: Item? { items.first { $0.result == result && result != .pass } }
    }

    public static let rateTolerance = 0.85...1.15

    public static func judge(_ facts: Facts) -> Report {
        var items: [Item] = []
        switch facts.microphone {
        case let .failed(failure):
            items.append(Item(.microphoneFailed(failure), .fail))
        case let .opened(track, status):
            items.append(Item(.microphoneOpened(status, sampleRate: track.sampleRate), .pass))
            let ratio = track.ratio(over: facts.seconds)
            if !rateTolerance.contains(ratio) { items.append(Item(.microphoneFrames(ratio: ratio), .fail)) }
            if (track.peakDBFS ?? -.infinity) < voiceDBFS { items.append(Item(.microphoneQuiet, .warn)) }
        }
        switch facts.remote {
        case .notNeeded:
            break
        case .failed:
            items.append(Item(.remoteFailed, .fail))
        case let .opened(track):
            items.append(Item(.remoteOpened(sampleRate: track.sampleRate), .pass))
            let ratio = track.ratio(over: facts.seconds)
            if !rateTolerance.contains(ratio) { items.append(Item(.remoteFrames(ratio: ratio), .fail)) }
        }
        if facts.outputLooksHFP { items.append(Item(.outputHFP, .warn)) }
        let diskOK = facts.freeBytes.map(DiskSpaceRule.allowsStart(freeBytes:)) ?? true
        items.append(Item(.disk(facts.freeBytes), diskOK ? .pass : .fail))
        if !facts.claudeFound { items.append(Item(.claudeMissing, .warn)) }
        if !facts.modelsReady { items.append(Item(.modelsMissing, .warn)) }
        return Report(items: items)
    }
}
