import Foundation
import DesignSystem
import MeetingDomain

public enum MeetingDisplay {
    public static let levelFloorDBFS: Float = -60

    public static func title(_ id: String, meetings: [MeetingSummary], recording: MeetingMeta? = nil) -> String {
        if let summary = meetings.first(where: { $0.id == id }) { return summary.displayTitle() }
        if let recording, recording.id == id { return MeetingTitle.display(recording, minutesTitle: nil) }
        return id
    }

    public static func ready(_ notice: ReadyNotice, meetings: [MeetingSummary]) -> String {
        let text: MeetingText = switch notice.kind {
        case .finalizeFailed: .readyFinalizeFailed
        }
        return title(notice.meetingID, meetings: meetings) + text.text
    }

    public static func listDate(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%d:%02d", clock.hour ?? 0, clock.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return "\(MeetingText.dateToday.text) \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "\(MeetingText.dateYesterday.text) \(time)"
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let sameYear = calendar.component(.year, from: now) == parts.year
        let day = String(format: "%d/%d", parts.month ?? 0, parts.day ?? 0)
        return sameYear ? "\(day) \(time)" : "\(parts.year ?? 0)/\(day)"
    }

    public static func caption(_ meta: MeetingMeta, now: Date, calendar: Calendar = .current) -> String {
        [listDate(meta.startedAt, now: now, calendar: calendar), duration(meta), listCaption(meta)]
            .compactMap { $0 }
            .joined(separator: "・")
    }

    public static func duration(_ meta: MeetingMeta) -> String? {
        guard let ended = meta.endedAt else { return nil }
        let minutes = max(0, Int((ended.timeIntervalSince(meta.startedAt) / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes)\(MeetingText.durationMinutes.text)" }
        return "\(minutes / 60)\(MeetingText.durationHours.text)\(minutes % 60)\(MeetingText.durationMinutes.text)"
    }

    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }

    public static func levelFraction(_ dbfs: Float) -> Double {
        guard dbfs.isFinite else { return 0 }
        return Double(max(0, min(1, (dbfs - levelFloorDBFS) / -levelFloorDBFS)))
    }

    public struct FinalizeLine: Equatable, Sendable {
        public var status: MeetingText
        public var failure: MeetingText?
        public var step: MeetingText?
        public var fraction: Double?
        public var audioRetained: Bool
        public var estimate: String?
    }

    public static func finalizeLine(
        state: FinalizeState, progress: FinalizeProgress?, hasAudio: Bool, audioSeconds: TimeInterval? = nil, othersWaiting: Int = 0
    ) -> FinalizeLine {
        let current = progress?.state ?? state
        var line = FinalizeLine(status: MeetingMessages.finalize(current), audioRetained: hasAudio)
        if case let .failed(failure) = current { line.failure = MeetingMessages.finalizeFailure(failure) }
        if current == .running, let progress, let step = MeetingMessages.step(progress.step) {
            line.step = step
            line.fraction = max(0, min(1, progress.fraction))
        }
        if hasAudio, current.isWaitingOrRunning {
            line.estimate = finalizeEstimate(audioSeconds: audioSeconds, othersWaiting: current == .pending ? othersWaiting : 0)
        }
        return line
    }

    public static func finalizeEstimate(audioSeconds: TimeInterval?, othersWaiting: Int) -> String? {
        var parts: [String] = []
        if let minutes = audioSeconds.flatMap(WaitEstimate.finalizeMinutes) {
            parts.append(String(format: MeetingText.estimateFinalize.text, minutes))
        }
        if othersWaiting > 0 {
            parts.append(String(format: MeetingText.estimateQueue.text, othersWaiting))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }

    public static func rowAction(_ action: MeetingText, title: String) -> String {
        "\(action.text)（\(title)）"
    }

    public static func canRefinalize(_ summary: MeetingSummary, progress: FinalizeProgress?, recordingID: String?) -> Bool {
        guard summary.hasAudio, summary.id != recordingID else { return false }
        switch progress?.state ?? summary.meta.finalize {
        case .done, .running: return false
        case .pending:
            return progress == nil
        case .failed: return true
        }
    }

    public static func canName(_ summary: MeetingSummary, progress: FinalizeProgress?, recordingID: String?) -> Bool {
        guard summary.id != recordingID else { return false }
        return (progress?.state ?? summary.meta.finalize) != .running
    }

    /// 誤りの候補を探せるか（確定版の文字起こしがあり、録音中でない）
    public static func canFindCandidates(_ summary: MeetingSummary, progress: FinalizeProgress?, recordingID: String?) -> Bool {
        guard summary.id != recordingID else { return false }
        return (progress?.state ?? summary.meta.finalize) == .done
    }

    public static func listCaption(_ meta: MeetingMeta) -> String {
        let origin = meta.importedFrom.map { "\(MeetingText.importedLabel.text): \($0)" } ?? MeetingMessages.scene(meta.setup.scene).text
        return origin + meta.setup.tags.map { "・" + $0 }.joined()
    }
}
