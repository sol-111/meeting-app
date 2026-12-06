import Foundation
import MeetingDomain

public enum QuickOpenCommand: String, CaseIterable, Equatable, Sendable {
    case start, stop, openRecording, soundCheck, list, guide

    public var label: MeetingText {
        switch self {
        case .start: .menuStart
        case .stop: .menuStop
        case .openRecording: .menuOpenRoom
        case .soundCheck: .soundCheck
        case .list: .menuOpenList
        case .guide: .menuGuide
        }
    }

    public var needsList: Bool {
        switch self {
        case .soundCheck, .list: true
        case .start, .stop, .openRecording, .guide: false
        }
    }
}

public enum QuickOpenItem: Equatable, Hashable, Sendable, Identifiable {
    case meeting(id: String, title: String, caption: String)
    case command(QuickOpenCommand)

    public var id: String {
        switch self {
        case let .meeting(id, _, _): "meeting:\(id)"
        case let .command(command): "command:\(command.rawValue)"
        }
    }

    public var title: String {
        switch self {
        case let .meeting(_, title, _): title
        case let .command(command): command.label.text
        }
    }
}

public enum QuickOpen {
    public static let meetingLimit = 20

    public struct Context: Equatable, Sendable {
        public var canStart: Bool
        public var recording: Bool
        public var liveRoom: Bool

        public init(canStart: Bool, recording: Bool, liveRoom: Bool) {
            self.canStart = canStart
            self.recording = recording
            self.liveRoom = liveRoom
        }
    }

    public static func commands(_ context: Context) -> [QuickOpenCommand] {
        QuickOpenCommand.allCases.filter { command in
            switch command {
            case .start, .soundCheck: context.canStart
            case .stop: context.recording
            case .openRecording: context.liveRoom
            case .list, .guide: true
            }
        }
    }

    public static func items(
        _ query: String, meetings: [MeetingSummary], context: Context, timeZone: TimeZone = .current
    ) -> [QuickOpenItem] {
        let needle = normalize(query)
        let commands = commands(context).filter { matches(needle, [$0.label.text]) }.map(QuickOpenItem.command)
        let found = meetings.sorted { $0.meta.startedAt > $1.meta.startedAt }.compactMap { summary -> QuickOpenItem? in
            let title = summary.displayTitle(timeZone: timeZone)
            let caption = caption(summary.meta, timeZone: timeZone)
            guard matches(needle, [title, caption] + summary.meta.setup.tags) else { return nil }
            return .meeting(id: summary.id, title: title, caption: caption)
        }
        return commands + found.prefix(meetingLimit)
    }

    public static func move(_ selection: Int, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, min(count - 1, selection + step))
    }

    static func caption(_ meta: MeetingMeta, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: meta.startedAt)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return ([date] + meta.setup.tags).joined(separator: " ")
    }

    static func matches(_ needle: String, _ haystack: [String]) -> Bool {
        guard !needle.isEmpty else { return true }
        let words = needle.split(separator: " ").map(String.init)
        let text = haystack.map(normalize).joined(separator: " ")
        return words.allSatisfy(text.contains)
    }

    static func normalize(_ text: String) -> String {
        let width = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        return width.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
