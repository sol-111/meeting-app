import Foundation
import MCPKit
import MeetingDomain

/// 会議の記録を MCP で返す形（キーは snake_case。日時は利用者の時刻帯の ISO 8601）
enum MeetingJSON {
    static func meeting(_ summary: MeetingSummary, timeZone: TimeZone) -> [String: JSONValue] {
        let meta = summary.meta
        var object: [String: JSONValue] = [
            "id": .string(meta.id),
            "title": .string(summary.displayTitle(timeZone: timeZone)),
            "started_at": .string(timestamp(meta.startedAt, timeZone: timeZone)),
            "status": .string(status(summary)),
            "tags": .array(meta.setup.tags.map(JSONValue.string)),
            "scene": .string(meta.setup.scene.rawValue),
        ]
        if let endedAt = meta.endedAt { object["ended_at"] = .string(timestamp(endedAt, timeZone: timeZone)) }
        if let app = meta.setup.app { object["app"] = .string(app.rawValue) }
        return object
    }

    /// recording は録音中（読めた所まで）。finalizing は会議の後の文字起こし（②）の待ちか途中
    static func status(_ summary: MeetingSummary) -> String {
        guard summary.meta.endedAt != nil else { return "recording" }
        switch summary.meta.finalize {
        case .pending, .running: return summary.hasAudio ? "finalizing" : "ended"
        case .done, .failed: return "ended"
        }
    }

    static func timestamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// `YYYY-MM-DD` の形なら、その文字列
    static func isoDay(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1900...2999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        return trimmed
    }
}
