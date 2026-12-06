import Foundation

public enum RegressionCondition: String, CaseIterable, Codable, Sendable {
    case builtIn = "built-in"
    case headsetA2DP = "headset-a2dp"
    case headsetHFP = "headset-hfp"
    case bluetoothDefaultInput = "bluetooth-default-input"
    case deviceSwitch = "device-switch"
    case meetingAppMic = "meeting-app-mic"
    case soak

    public var expectsRemoteSpeech: Bool {
        self == .soak
    }
}

public struct RegressionRun: Codable, Equatable, Sendable {
    public var condition: RegressionCondition
    public var at: Date
    public var seconds: Double
    public var worst: Int
    public var reasons: [String]
    public var finals: [String: Int]
    public var verdict: RegressionCheck.Verdict
    public var finalizeRatio: Double?

    public init(
        condition: RegressionCondition, at: Date, seconds: Double, worst: HealthLevel, reasons: [String], finals: [AudioTrack: Int],
        verdict: RegressionCheck.Verdict, finalizeRatio: Double? = nil
    ) {
        self.condition = condition
        self.at = at
        self.seconds = seconds
        self.worst = worst.rawValue
        self.reasons = reasons
        self.finals = Dictionary(uniqueKeysWithValues: finals.map { ($0.key.rawValue, $0.value) })
        self.verdict = verdict
        self.finalizeRatio = finalizeRatio
    }
}

public enum RegressionCheck {
    public enum Verdict: String, Codable, Equatable, Sendable, Comparable {
        case pass
        case warn
        case fail
        case missing

        private var rank: Int {
            switch self {
            case .pass: 0
            case .warn: 1
            case .missing: 2
            case .fail: 3
            }
        }

        public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
    }

    public static let finalizeRatioLimit = WaitEstimate.finalizeSecondsPerAudioSecond * 2

    public struct Tally: Equatable, Sendable {
        public var worst: HealthLevel = .good
        public var reasons: [String] = []
        public var finals: [AudioTrack: Int] = [:]

        public init() {}

        public mutating func record(_ health: RecordingHealth) {
            worst = max(worst, health.level)
            for finding in health.issues where finding.level > .good {
                let reason = "\(finding.issue.track.rawValue).\(finding.issue.kind.rawValue)"
                if !reasons.contains(reason) { reasons.append(reason) }
            }
        }

        public mutating func finalized(_ track: AudioTrack) {
            finals[track, default: 0] += 1
        }
    }

    public static func judge(_ tally: Tally, condition: RegressionCondition, finalizeRatio: Double? = nil) -> Verdict {
        if tally.worst == .bad { return .fail }
        if condition.expectsRemoteSpeech, (tally.finals[.remote] ?? 0) == 0 { return .fail }
        if let finalizeRatio, !finalizeRatio.isFinite || finalizeRatio > finalizeRatioLimit { return .fail }
        if tally.worst == .caution { return .warn }
        return .pass
    }

    public struct Row: Equatable, Sendable {
        public var condition: RegressionCondition
        public var verdict: Verdict
        public var run: RegressionRun?
    }

    public static func report(_ runs: [RegressionRun]) -> [Row] {
        RegressionCondition.allCases.map { condition in
            let latest = runs.filter { $0.condition == condition }.max { $0.at < $1.at }
            return Row(condition: condition, verdict: latest?.verdict ?? .missing, run: latest)
        }
    }

    public static func overall(_ rows: [Row]) -> Verdict {
        rows.map(\.verdict).max() ?? .missing
    }

    public static func parse(_ jsonl: String) -> (runs: [RegressionRun], skipped: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var runs: [RegressionRun] = []
        var skipped = 0
        for line in jsonl.split(whereSeparator: \.isNewline) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if let run = try? decoder.decode(RegressionRun.self, from: Data(line.utf8)) {
                runs.append(run)
            } else {
                skipped += 1
            }
        }
        return (runs, skipped)
    }

    public static func line(_ run: RegressionRun) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(run), as: UTF8.self)
    }
}
