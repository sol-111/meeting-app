import Foundation

public struct SpeakerNames: Equatable, Sendable {
    public static let maxLength = 40
    public static let samplesPerSpeaker = 3

    public private(set) var names: [SpeakerLabel: String]

    public init(_ names: [SpeakerLabel: String] = [:]) {
        self.names = names.filter { Self.isNameable($0.key) }
    }

    public var isEmpty: Bool { names.isEmpty }

    public static func isNameable(_ label: SpeakerLabel) -> Bool {
        label.channel == .me || label.number != nil
    }

    public static func normalize(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxLength else { return nil }
        guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }

    public mutating func set(_ label: SpeakerLabel, _ text: String) {
        guard Self.isNameable(label) else { return }
        names[label] = Self.normalize(text)
    }

    public func name(for label: SpeakerLabel, _ naming: SpeakerNaming) -> String {
        names[label] ?? label.name(naming)
    }

    public static func samples(_ utterances: [Utterance], perSpeaker: Int = samplesPerSpeaker) -> [SpeakerSample] {
        var order: [SpeakerLabel] = []
        var texts: [SpeakerLabel: [String]] = [:]
        for u in utterances.sorted(by: { $0.start < $1.start }) where isNameable(u.speaker) {
            if texts[u.speaker] == nil { order.append(u.speaker) }
            if texts[u.speaker, default: []].count < perSpeaker { texts[u.speaker, default: []].append(u.text) }
        }
        return order.map { SpeakerSample(label: $0, texts: texts[$0] ?? []) }
    }
}

public struct SpeakerSample: Equatable, Sendable, Identifiable {
    public var label: SpeakerLabel
    public var texts: [String]

    public var id: SpeakerLabel { label }

    public init(label: SpeakerLabel, texts: [String]) {
        self.label = label
        self.texts = texts
    }
}

extension SpeakerNames: Codable {
    /// 前の版が書いた `automatic`（外の文字起こしで自動で付けた印）は読まずに捨て、名前だけを使う
    private struct Entry: Codable {
        var channel: Channel
        var speaker: Int?
        var name: String
    }

    public init(from decoder: any Decoder) throws {
        let entries = try decoder.singleValueContainer().decode([Entry].self)
        var names: [SpeakerLabel: String] = [:]
        for entry in entries {
            if let number = entry.speaker, number < 1 { continue }
            let label = SpeakerLabel(channel: entry.channel, number: entry.speaker)
            guard Self.isNameable(label), let name = Self.normalize(entry.name) else { continue }
            names[label] = name
        }
        self.init(names)
    }

    public func encode(to encoder: any Encoder) throws {
        let channels = Channel.allCases
        let entries = names
            .sorted { lhs, rhs in
                let l = (channels.firstIndex(of: lhs.key.channel) ?? 0, lhs.key.number ?? 0)
                let r = (channels.firstIndex(of: rhs.key.channel) ?? 0, rhs.key.number ?? 0)
                return l < r
            }
            .map { Entry(channel: $0.key.channel, speaker: $0.key.number, name: $0.value) }
        var c = encoder.singleValueContainer()
        try c.encode(entries)
    }
}
