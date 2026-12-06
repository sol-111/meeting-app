import Foundation

/// 録音が録れているかの見張り（docs/decisions/2026-12-04_meeting-recording-safety.md「2. 健全性の見張り」）。
/// 経路ごとの数を数秒ごとに受け取り、緑・黄・赤の 1 つにまとめる。時刻は呼ぶ側が渡す
public enum HealthLevel: Int, Comparable, Equatable, Sendable, CaseIterable {
    case good
    case caution
    case bad

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum HealthIssue: Equatable, Sendable {
    /// 届くフレームが開いた周波数と合わない（比。1 が正しい）
    case frameRate(AudioTrack, ratio: Double)
    /// 声の大きさの音が続いているのに ① の確定の行が出ない（声のあった秒数）
    case noTranscript(AudioTrack, voicedSeconds: Double)
    /// 録音ファイルの長さが経過時間に遅れている（秒）
    case fileBehind(AudioTrack, seconds: Double)
    /// 直近の間に無音で埋めた割合
    case silenceFilled(AudioTrack, ratio: Double)

    public var track: AudioTrack {
        switch self {
        case let .frameRate(track, _), let .noTranscript(track, _), let .fileBehind(track, _), let .silenceFilled(track, _): track
        }
    }

    public var kind: Kind {
        switch self {
        case .frameRate: .frameRate
        case .noTranscript: .noTranscript
        case .fileBehind: .fileBehind
        case .silenceFilled: .silenceFilled
        }
    }

    public enum Kind: String, Equatable, Sendable, CaseIterable {
        case frameRate
        case noTranscript
        case fileBehind
        case silenceFilled
    }
}

public struct RecordingHealth: Equatable, Sendable {
    public var level: HealthLevel
    /// 悪い順（いちばん悪いものが先頭）
    public var issues: [Finding]

    public struct Finding: Equatable, Sendable {
        public var issue: HealthIssue
        public var level: HealthLevel

        public init(_ issue: HealthIssue, _ level: HealthLevel) {
            self.issue = issue
            self.level = level
        }
    }

    public static let good = RecordingHealth(level: .good, issues: [])

    public init(level: HealthLevel, issues: [Finding]) {
        self.level = level
        self.issues = issues
    }

    /// 印として変わったか（数の細かな揺れでは描き直さない）
    public var signature: [String] {
        [String(level.rawValue)] + issues.map { "\($0.issue.track.rawValue).\($0.issue.kind.rawValue).\($0.level.rawValue)" }
    }
}

/// 経路ごとの累計（録音を始めてから）
public struct TrackCounters: Equatable, Sendable {
    /// 届いたフレーム（機器の周波数のまま）
    public var inputFrames: Int64
    /// 届いた音を秒に直したもの（フレームを開いた周波数で割ったものの累計。周波数が途中で変わっても合う）
    public var inputSeconds: Double
    /// ファイルに書いた長さ（秒。無音で埋めたぶんを含む）
    public var writtenSeconds: Double
    /// 無音で埋めた長さ（秒）
    public var filledSeconds: Double

    public init(inputFrames: Int64 = 0, inputSeconds: Double = 0, writtenSeconds: Double = 0, filledSeconds: Double = 0) {
        self.inputFrames = inputFrames
        self.inputSeconds = inputSeconds
        self.writtenSeconds = writtenSeconds
        self.filledSeconds = filledSeconds
    }
}
public struct HealthWatch: Equatable, Sendable {
    public static let interval: TimeInterval = 5
    /// 録音の始めと機器の作り直しのあとは、この秒数のあいだ周波数・遅れ・埋めを見ない（開くまでの空きを数えない）
    public static let warmup: TimeInterval = 10
    public static let rateCaution = 0.85...1.15
    public static let rateBad = 0.6...1.5
    public static let fileBehindCaution: TimeInterval = 5
    public static let fileBehindBad: TimeInterval = 15
    public static let filledCaution = 0.2
    public static let filledBad = 0.5
    public static let voicedCaution: TimeInterval = 30
    public static let voicedBad: TimeInterval = 60

    private struct Mark: Equatable, Sendable {
        var at: Date
        var counters: TrackCounters
    }

    public private(set) var current = RecordingHealth.good
    private var marks: [AudioTrack: Mark] = [:]
    private var quietUntil: [AudioTrack: Date] = [:]
    private var voicedSinceFinal: [AudioTrack: TimeInterval] = [:]
    private var lastEvaluated: Date
    private let startedAt: Date

    public init(startedAt: Date) {
        self.startedAt = startedAt
        lastEvaluated = startedAt
    }

    /// 1 秒ごとの大きさ。声の大きさなら、最後の確定からの声の秒数に足す
    public mutating func heard(_ track: AudioTrack, voiced: Bool, seconds: TimeInterval = 1) {
        guard voiced else { return }
        voicedSinceFinal[track, default: 0] += seconds
    }

    /// その経路の ① の確定の行が出た
    public mutating func finalized(_ track: AudioTrack) {
        voicedSinceFinal[track] = 0
    }

    /// 機器を作り直した。開き直すまでの空きを数えない
    public mutating func deviceChanged(_ track: AudioTrack, at now: Date) {
        quietUntil[track] = now.addingTimeInterval(Self.warmup)
        marks[track] = nil
        voicedSinceFinal[track] = 0
    }

    public func isDue(now: Date) -> Bool {
        now.timeIntervalSince(lastEvaluated) >= Self.interval
    }

    /// 印が変わったときだけ返す
    public mutating func evaluate(now: Date, counters: [AudioTrack: TrackCounters]) -> RecordingHealth? {
        lastEvaluated = now
        var findings: [RecordingHealth.Finding] = []
        let elapsed = now.timeIntervalSince(startedAt)
        for track in AudioTrack.allCases {
            guard let counter = counters[track] else { continue }
            let quiet = elapsed < Self.warmup || (quietUntil[track].map { now < $0 } ?? false)
            if !quiet, let mark = marks[track] {
                findings += Self.windowFindings(track, from: mark, to: Mark(at: now, counters: counter))
            }
            if !quiet {
                let behind = elapsed - counter.writtenSeconds
                if let level = Self.level(behind, caution: Self.fileBehindCaution, bad: Self.fileBehindBad) {
                    findings.append(.init(.fileBehind(track, seconds: behind), level))
                }
            }
            let voiced = voicedSinceFinal[track] ?? 0
            if let level = Self.level(voiced, caution: Self.voicedCaution, bad: Self.voicedBad) {
                findings.append(.init(.noTranscript(track, voicedSeconds: voiced), level))
            }
            if !quiet || marks[track] == nil { marks[track] = Mark(at: now, counters: counter) }
        }
        findings = findings.enumerated().sorted { ($0.element.level, -$0.offset) > ($1.element.level, -$1.offset) }.map(\.element)
        let health = RecordingHealth(level: findings.map(\.level).max() ?? .good, issues: findings)
        let changed = health.signature != current.signature
        current = health
        return changed ? health : nil
    }

    private static func windowFindings(_ track: AudioTrack, from mark: Mark, to now: Mark) -> [RecordingHealth.Finding] {
        let wall = now.at.timeIntervalSince(mark.at)
        guard wall > 0 else { return [] }
        var findings: [RecordingHealth.Finding] = []
        let ratio = (now.counters.inputSeconds - mark.counters.inputSeconds) / wall
        if !rateBad.contains(ratio) {
            findings.append(.init(.frameRate(track, ratio: ratio), .bad))
        } else if !rateCaution.contains(ratio) {
            findings.append(.init(.frameRate(track, ratio: ratio), .caution))
        }
        let written = now.counters.writtenSeconds - mark.counters.writtenSeconds
        if written > 0 {
            let filled = (now.counters.filledSeconds - mark.counters.filledSeconds) / written
            if let level = level(filled, caution: filledCaution, bad: filledBad) {
                findings.append(.init(.silenceFilled(track, ratio: filled), level))
            }
        }
        return findings
    }

    private static func level(_ value: Double, caution: Double, bad: Double) -> HealthLevel? {
        if value >= bad { return .bad }
        if value >= caution { return .caution }
        return nil
    }
}
