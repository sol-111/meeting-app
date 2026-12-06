import Foundation

public enum Channel: String, Codable, CaseIterable, Sendable {
    case me
    case remote
    case room
    case inPerson

    public var isMicrophone: Bool { self != .remote }

    public var isNumbered: Bool { self != .me }

    var speakerPrefix: String {
        switch self {
        case .me: "自分"
        case .remote: "相手"
        case .room: "部屋"
        case .inPerson: "話者"
        }
    }
}

public enum MeetingScene: String, Codable, CaseIterable, Sendable {
    case web
    case roomToWeb
    case inPerson

    public var microphoneChannel: Channel {
        switch self {
        case .web: .me
        case .roomToWeb: .room
        case .inPerson: .inPerson
        }
    }

    public var capturesRemote: Bool { self != .inPerson }
}

public struct SpeakerLabel: Hashable, Codable, Sendable {
    public var channel: Channel
    public var number: Int?

    public static let me = SpeakerLabel(channel: .me, number: nil)

    public init(channel: Channel, number: Int?) {
        self.channel = channel
        self.number = channel.isNumbered ? number : nil
    }

    public var displayName: String { name(.final) }

    public func name(_ naming: SpeakerNaming) -> String {
        guard channel.isNumbered else { return channel.speakerPrefix }
        guard let number else {
            switch naming {
            case .live: return channel.speakerPrefix
            case .final: return "\(channel.speakerPrefix)（不明）"
            }
        }
        return "\(channel.speakerPrefix) \(number)"
    }
}

public enum SpeakerNaming: Sendable, Equatable {
    case live
    case final
}

public struct Utterance: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var speaker: SpeakerLabel
    public var start: Double
    public var end: Double
    public var text: String

    public var channel: Channel { speaker.channel }

    public init(id: UUID = UUID(), speaker: SpeakerLabel, start: Double, end: Double, text: String) {
        self.id = id
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }

    public func minutesLine(_ naming: SpeakerNaming, names: SpeakerNames = SpeakerNames()) -> String {
        "\(names.name(for: speaker, naming)): \(text)"
    }
}

extension Utterance: Codable {
    enum CodingKeys: String, CodingKey {
        case id, start, end, channel, speaker, text
    }

    public enum Failure: Error, Equatable, Sendable {
        case numberedMe
        case badSpeakerNumber(Int)
        case badTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let channel = try c.decode(Channel.self, forKey: .channel)
        let number = try c.decodeIfPresent(Int.self, forKey: .speaker)
        if let number {
            guard channel.isNumbered else { throw Failure.numberedMe }
            guard number >= 1 else { throw Failure.badSpeakerNumber(number) }
        }
        let start = try c.decode(Double.self, forKey: .start)
        let end = try c.decode(Double.self, forKey: .end)
        guard start.isFinite, end.isFinite, start >= 0, end >= start else { throw Failure.badTime }
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            speaker: SpeakerLabel(channel: channel, number: number),
            start: start,
            end: end,
            text: try c.decode(String.self, forKey: .text)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(speaker.channel, forKey: .channel)
        try c.encodeIfPresent(speaker.number, forKey: .speaker)
        try c.encode(text, forKey: .text)
    }
}

public enum TranscriptLog {
    public enum Failure: Error, Equatable, Sendable {
        case unreadableLine(Int)
    }

    public static func line(_ utterance: Utterance) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(utterance), as: UTF8.self)
    }

    public static func parse(_ text: String) throws -> [Utterance] {
        let decoder = JSONDecoder()
        var result: [Utterance] = []
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            do {
                result.append(try decoder.decode(Utterance.self, from: Data(line.utf8)))
            } catch {
                throw Failure.unreadableLine(index + 1)
            }
        }
        return result
    }

    public static func minutesText(_ utterances: [Utterance], naming: SpeakerNaming, names: SpeakerNames = SpeakerNames()) -> String {
        utterances.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map { $0.element.minutesLine(naming, names: names) }
            .joined(separator: "\n")
    }
}
