import Foundation

public enum MeetingChannel: Hashable, Sendable {
    case all
    case untagged
    case tag(String)

    public var tag: String? {
        if case let .tag(name) = self { return name }
        return nil
    }

    public func contains(_ summary: MeetingSummary) -> Bool {
        switch self {
        case .all: true
        case .untagged: summary.meta.setup.tags.isEmpty
        case let .tag(name): summary.meta.setup.tags.contains(name)
        }
    }
}

public struct MeetingChannelItem: Equatable, Sendable, Identifiable {
    public var channel: MeetingChannel
    public var count: Int

    public init(channel: MeetingChannel, count: Int) {
        self.channel = channel
        self.count = count
    }

    public var id: MeetingChannel { channel }
}

public enum MeetingChannels {
    public static func items(_ meetings: [MeetingSummary]) -> [MeetingChannelItem] {
        let tags = Set(meetings.flatMap(\.meta.setup.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let untagged = meetings.filter { $0.meta.setup.tags.isEmpty }.count
        return [MeetingChannelItem(channel: .all, count: meetings.count)]
            + (untagged > 0 ? [MeetingChannelItem(channel: .untagged, count: untagged)] : [])
            + tags.map { tag in MeetingChannelItem(channel: .tag(tag), count: meetings.filter { $0.meta.setup.tags.contains(tag) }.count) }
    }

    public static func listed(_ meetings: [MeetingSummary], channel: MeetingChannel, title: String) -> [MeetingSummary] {
        let words = title.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        return meetings.filter { summary in
            guard channel.contains(summary) else { return false }
            let name = summary.displayTitle().lowercased()
            return words.allSatisfy { name.contains($0) }
        }
    }

    public static func settle(_ channel: MeetingChannel, in meetings: [MeetingSummary]) -> MeetingChannel {
        items(meetings).contains { $0.channel == channel } ? channel : .all
    }
}
