import Foundation

public struct MicrophoneStallWatch: Equatable, Sendable {
    public static let quickAttempts = 3
    public static let backoffSeconds: Double = 30

    public enum Step: Equatable, Sendable {
        case wait
        case recover
        case recoverAndWarn
        case resumed
    }

    public private(set) var attempts = 0
    public private(set) var warned = false
    public private(set) var lastAttemptAt: Double?

    public init() {}

    public mutating func tick(now: Double, delivered: Bool, stalled: Bool) -> Step {
        if delivered {
            let wasWarned = warned
            self = Self()
            return wasWarned ? .resumed : .wait
        }
        guard stalled else { return .wait }
        let warns = attempts >= Self.quickAttempts && !warned
        if !warns, attempts >= Self.quickAttempts, let lastAttemptAt, now - lastAttemptAt < Self.backoffSeconds {
            return .wait
        }
        attempts += 1
        lastAttemptAt = now
        guard warns else { return .recover }
        warned = true
        return .recoverAndWarn
    }
}
