import Foundation
import MeetingDomain
import TranscriptDomain

/// 一覧の見出しごとのまとまり（今日・昨日・今週・それより前は月ごと）
public struct MeetingGroup: Equatable, Sendable, Identifiable {
    public var label: String
    public var meetings: [MeetingSummary]
    public var id: String { label }
}

extension MeetingDisplay {
    /// 並びは渡した順（新しい順）のまま、見出しでまとめる
    public static func groups(_ meetings: [MeetingSummary], now: Date, calendar: Calendar = .current) -> [MeetingGroup] {
        var groups: [MeetingGroup] = []
        for meeting in meetings {
            let label = groupLabel(meeting.meta.startedAt, now: now, calendar: calendar)
            if groups.last?.label == label {
                groups[groups.count - 1].meetings.append(meeting)
            } else if let index = groups.firstIndex(where: { $0.label == label }) {
                groups[index].meetings.append(meeting)
            } else {
                groups.append(MeetingGroup(label: label, meetings: [meeting]))
            }
        }
        return groups
    }

    public static func groupLabel(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return MeetingText.dateToday.text }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return MeetingText.dateYesterday.text
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear), date < now { return MeetingText.groupThisWeek.text }
        let parts = calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月"
    }

    /// 一覧の行の時刻（今日・昨日・今週は時刻だけ、それより前は 月/日 時刻）
    public static func rowTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%d:%02d", clock.hour ?? 0, clock.minute ?? 0)
        let label = groupLabel(date, now: now, calendar: calendar)
        if label == MeetingText.dateToday.text || label == MeetingText.dateYesterday.text { return time }
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日 \(time)"
    }

    /// 一覧の行の左の小さな札（会議のアプリ。無ければ場面）
    public static func appBadge(_ meta: MeetingMeta) -> String {
        if let app = meta.setup.app {
            return app == .arc ? "Arc" : app.displayName
        }
        switch meta.setup.scene {
        case .inPerson: return MeetingText.sceneInPerson.text
        case .web, .roomToWeb: return "Web"
        }
    }

    /// 話者の丸の頭文字（名前の最初の 1 字。番号だけの話者は番号）
    public static func speakerInitial(_ name: String, speaker: SpeakerLabel) -> String {
        if speaker.channel.isNumbered, let number = speaker.number, name == speaker.name(.final) || name == speaker.name(.live) {
            return "\(number)"
        }
        return name.first.map(String.init) ?? "?"
    }

    /// 話者の色の番号（自分は nil = 水色。ほかは経路と番号で決まる）
    public static func speakerColorIndex(_ speaker: SpeakerLabel, count: Int) -> Int? {
        guard speaker.channel != .me, count > 0 else { return nil }
        let base: Int = switch speaker.channel {
        case .me: 0
        case .remote: 0
        case .room: 2
        case .inPerson: 4
        }
        return (base + (speaker.number ?? 0)) % count
    }

    /// 会議の窓の一行（12月6日 10:00 · 45分 · Meet · 話者 4人）
    public static func roomMeta(_ meta: MeetingMeta, speakers: Int, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: meta.startedAt)
        let start = String(format: "%d月%d日 %d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
        return [start, duration(meta), appBadge(meta), speakers > 0 ? "話者 \(speakers)人" : nil]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// 全文をコピーするときの字（話者 時刻 の行と本文を、空行で区切る）
    public static func plainTranscript(_ lines: [NumberedLine], name: (SpeakerLabel) -> String) -> String {
        lines.map { line in
            "\(name(line.utterance.speaker))  \(LineNumbering.clock(line.utterance.start))\n\(line.utterance.text)"
        }
        .joined(separator: "\n\n")
    }

    /// 会議の中の検索（空白で区切った語を全部含む行。大文字小文字は区別しない）
    public static func matching(_ lines: [NumberedLine], query: String) -> [NumberedLine] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return lines }
        return lines.filter { line in words.allSatisfy { line.utterance.text.localizedCaseInsensitiveContains($0) } }
    }
}
