import Foundation

/// 録音中に一定の間隔で `meeting.json` へ録った時刻を書き、ディスクの空きを見る（docs/decisions/2026-12-04_meeting-recording-safety.md）
public struct RecordingCheckpoint: Equatable, Sendable {
    public static let interval: TimeInterval = 30

    public private(set) var lastAt: Date

    public init(startedAt: Date) {
        lastAt = startedAt
    }

    public mutating func isDue(now: Date) -> Bool {
        guard now.timeIntervalSince(lastAt) >= Self.interval else { return false }
        lastAt = now
        return true
    }
}

public enum DiskSpaceLevel: Int, Comparable, Equatable, Sendable, CaseIterable {
    case enough
    case low
    case critical

    public static let lowBytes: Int64 = 1_000_000_000
    public static let criticalBytes: Int64 = 300_000_000

    public init(freeBytes: Int64) {
        if freeBytes < Self.criticalBytes {
            self = .critical
        } else if freeBytes < Self.lowBytes {
            self = .low
        } else {
            self = .enough
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct DiskSpaceWatch: Equatable, Sendable {
    public private(set) var reported: DiskSpaceLevel = .enough

    public init() {}

    /// 前に知らせたより悪くなったときだけ返す。空きが戻ったら、次に悪くなったときにまた知らせる
    public mutating func check(freeBytes: Int64) -> DiskSpaceLevel? {
        let level = DiskSpaceLevel(freeBytes: freeBytes)
        if level < reported { reported = level }
        guard level > reported else { return nil }
        reported = level
        return level
    }
}

/// 主スレッドの応答の見張り。別のスレッドから 1 秒ごとに `poll` を呼び、主スレッドが応えたら `responded` を呼ぶ
public struct MainThreadStall: Equatable, Sendable {
    public static let threshold: TimeInterval = 2

    public enum Event: Equatable, Sendable {
        case began(seconds: TimeInterval)
        case ended(seconds: TimeInterval)
    }

    public private(set) var lastResponse: Date
    public private(set) var stalled = false

    public init(now: Date) {
        lastResponse = now
    }

    public mutating func poll(now: Date) -> Event? {
        let waited = now.timeIntervalSince(lastResponse)
        guard !stalled, waited >= Self.threshold else { return nil }
        stalled = true
        return .began(seconds: waited)
    }

    public mutating func responded(at now: Date) -> Event? {
        let waited = now.timeIntervalSince(lastResponse)
        lastResponse = max(lastResponse, now)
        guard stalled else { return nil }
        stalled = false
        return .ended(seconds: waited)
    }
}
