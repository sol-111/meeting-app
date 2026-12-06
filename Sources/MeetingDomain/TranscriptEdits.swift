import Foundation
import TranscriptDomain

public struct TranscriptLineEdit: Codable, Equatable, Sendable {
    public var utteranceID: UUID
    public var channel: Channel
    public var start: Double
    public var end: Double
    public var before: String
    public var text: String?
    public var speaker: SpeakerLabel?

    public init(anchor: Utterance, text: String? = nil, speaker: SpeakerLabel? = nil) {
        utteranceID = anchor.id
        channel = anchor.channel
        start = anchor.start
        end = anchor.end
        before = anchor.text
        self.text = text
        self.speaker = speaker
    }

    public var isEmpty: Bool { text == nil && speaker == nil }
}

public struct TranscriptEdits: Codable, Equatable, Sendable {
    public static let minimumOverlap = 0.5
    public static let maxTextLength = 2000

    public var lines: [TranscriptLineEdit]
    public var updatedAt: Date?

    public init(lines: [TranscriptLineEdit] = [], updatedAt: Date? = nil) {
        self.lines = lines
        self.updatedAt = updatedAt
    }

    public enum Rejection: Error, Equatable, Sendable {
        case emptyText
        case tooLong
        case otherChannel
        case sameSpeaker
    }

    public struct Applied: Equatable, Sendable {
        public var utterances: [Utterance]
        public var edited: Set<UUID>
        public var unanchored: Int

        public init(utterances: [Utterance], edited: Set<UUID> = [], unanchored: Int = 0) {
            self.utterances = utterances
            self.edited = edited
            self.unanchored = unanchored
        }
    }

    public func apply(_ utterances: [Utterance]) -> Applied {
        var result = utterances
        var edited: Set<UUID> = []
        var unanchored = 0
        for edit in lines where !edit.isEmpty {
            guard let index = Self.anchor(edit, in: result) else {
                unanchored += 1
                continue
            }
            if let text = edit.text { result[index].text = text }
            if let speaker = edit.speaker, speaker.channel == result[index].channel { result[index].speaker = speaker }
            edited.insert(result[index].id)
        }
        return Applied(utterances: result, edited: edited, unanchored: unanchored)
    }

    static func anchor(_ edit: TranscriptLineEdit, in utterances: [Utterance]) -> Int? {
        if let exact = utterances.firstIndex(where: { $0.id == edit.utteranceID }) { return exact }
        var best: (index: Int, overlap: Double)?
        for (index, utterance) in utterances.enumerated() where utterance.channel == edit.channel {
            let shared = min(edit.end, utterance.end) - max(edit.start, utterance.start)
            let shorter = min(edit.end - edit.start, utterance.end - utterance.start)
            guard shared > 0, shorter > 0 else { continue }
            let longer = max(edit.end - edit.start, utterance.end - utterance.start)
            let overlap = shared / longer
            guard overlap >= minimumOverlap, overlap > (best?.overlap ?? 0) else { continue }
            best = (index, overlap)
        }
        return best?.index
    }

    public mutating func setText(_ text: String, of line: Utterance, original: Utterance) throws(Rejection) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .emptyText }
        guard trimmed.count <= Self.maxTextLength else { throw .tooLong }
        update(line) { $0.text = trimmed == original.text ? nil : trimmed }
    }

    public mutating func setSpeaker(_ speaker: SpeakerLabel, of line: Utterance, original: Utterance) throws(Rejection) {
        guard speaker.channel == line.channel else { throw .otherChannel }
        update(line) { $0.speaker = speaker == original.speaker ? nil : speaker }
    }

    public mutating func merge(_ from: SpeakerLabel, into: SpeakerLabel, lines current: [Utterance], originals: [Utterance]) throws(Rejection) {
        guard from.channel == into.channel else { throw .otherChannel }
        guard from != into else { throw .sameSpeaker }
        let byID = Dictionary(originals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for line in current where line.speaker == from {
            let original = byID[line.id] ?? line
            update(line) { $0.speaker = into == original.speaker ? nil : into }
        }
    }

    public mutating func revert(_ line: Utterance) {
        lines.removeAll { Self.anchor($0, in: [line]) != nil }
    }

    private mutating func update(_ line: Utterance, _ change: (inout TranscriptLineEdit) -> Void) {
        if let index = lines.firstIndex(where: { Self.anchor($0, in: [line]) != nil }) {
            lines[index].utteranceID = line.id
            lines[index].start = line.start
            lines[index].end = line.end
            change(&lines[index])
            if lines[index].isEmpty { lines.remove(at: index) }
            return
        }
        var edit = TranscriptLineEdit(anchor: line)
        change(&edit)
        if !edit.isEmpty { lines.append(edit) }
    }

    public mutating func apply(_ change: TranscriptChange, to raw: [Utterance], at now: Date) throws(TranscriptEditRefusal) {
        let shown = apply(raw).utterances
        var target: (shown: Utterance, original: Utterance)?
        switch change {
        case let .text(id, _), let .speaker(id, _), let .revert(id):
            guard let index = shown.firstIndex(where: { $0.id == id }) else { throw .notFound }
            target = (shown[index], raw[index])
        case .merge:
            break
        }
        do throws(Rejection) {
            switch (change, target) {
            case let (.text(_, text), .some(found)):
                try setText(text, of: found.shown, original: found.original)
            case let (.speaker(_, speaker), .some(found)):
                try setSpeaker(speaker, of: found.shown, original: found.original)
            case let (.revert, .some(found)):
                revert(found.shown)
            case let (.merge(from, into), _):
                try merge(from, into: into, lines: shown, originals: raw)
            case (.text, .none), (.speaker, .none), (.revert, .none):
                return
            }
        } catch {
            throw .rejected(error)
        }
        updatedAt = now
    }

    public static func decode(_ data: Data) throws -> TranscriptEdits {
        try JSONDecoder().decode(TranscriptEdits.self, from: data)
    }
}

public enum TranscriptChange: Equatable, Sendable {
    case text(UUID, String)
    case speaker(UUID, SpeakerLabel)
    case revert(UUID)
    case merge(from: SpeakerLabel, into: SpeakerLabel)
}

public enum TranscriptEditRefusal: Error, Equatable, Sendable {
    case busy
    case notFound
    case unreadable
    case write
    case rejected(TranscriptEdits.Rejection)
}
