import Foundation
import MeetingDomain

public enum HealthDisplay {
    public static func line(_ finding: RecordingHealth.Finding) -> String {
        let track = MeetingMessages.level(finding.issue.track).text
        switch finding.issue {
        case let .frameRate(_, ratio):
            return String(format: MeetingText.healthFrameRate.text, track, String(format: "%.2f", ratio))
        case let .noTranscript(_, voiced):
            return String(format: MeetingText.healthNoTranscript.text, track, String(Int(voiced.rounded())))
        case let .fileBehind(_, seconds):
            return String(format: MeetingText.healthFileBehind.text, track, String(Int(seconds.rounded())))
        case let .silenceFilled(_, ratio):
            return String(format: MeetingText.healthSilenceFilled.text, track, String(Int((ratio * 100).rounded())))
        }
    }

    public static func summary(_ health: RecordingHealth) -> String? {
        health.issues.first.map(line)
    }

    public static func label(_ level: HealthLevel) -> MeetingText {
        switch level {
        case .good: .healthGood
        case .caution: .healthCaution
        case .bad: .healthBad
        }
    }

    public static func menuBarLabel(recording: Bool, level: HealthLevel) -> String {
        guard recording else { return MeetingText.title.text }
        return "\(MeetingText.recording.text)、\(label(level).text)"
    }

        public static func menuBarSymbol(recording: Bool, level: HealthLevel, ready: [ReadyNotice] = []) -> String {
        guard recording else {
            return ready.isEmpty ? "waveform" : "exclamationmark.bubble"
        }
        switch level {
        case .good: return "record.circle.fill"
        case .caution: return "exclamationmark.triangle.fill"
        case .bad: return "exclamationmark.octagon.fill"
        }
    }
}
