import Foundation

public enum WaitEstimate {
    public static let finalizeSecondsPerAudioSecond = 200.0 / (57 * 60)

    public static func finalizeMinutes(audioSeconds: TimeInterval) -> Int? {
        guard audioSeconds.isFinite, audioSeconds > 0 else { return nil }
        return max(1, Int((audioSeconds * finalizeSecondsPerAudioSecond / 60).rounded(.up)))
    }

    public static func audioSeconds(_ meta: MeetingMeta) -> TimeInterval? {
        guard let end = meta.endedAt ?? meta.recordedUntil else { return nil }
        let seconds = end.timeIntervalSince(meta.startedAt)
        return seconds > 0 ? seconds : nil
    }

    public static func othersWaiting(_ meetings: [MeetingSummary], excluding id: String) -> Int {
        meetings.filter { $0.id != id && $0.hasAudio && $0.meta.finalize.isWaitingOrRunning }.count
    }
}

extension FinalizeState {
    public var isWaitingOrRunning: Bool {
        switch self {
        case .pending, .running: true
        case .done, .failed: false
        }
    }
}
