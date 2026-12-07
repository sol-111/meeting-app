import Foundation
import TranscriptDomain

/// 読む文字起こし（② の確定版があればそれ、無ければ ① 会議中のもの）
public enum TranscriptSource: String, Codable, Equatable, Sendable {
    /// ② の確定版（`transcript.jsonl`）
    case final
    /// ① 会議中の文字起こし（`transcript.live.jsonl`）
    case live

    public var naming: SpeakerNaming {
        switch self {
        case .final: .final
        case .live: .live
        }
    }
}

public struct NumberedLine: Equatable, Sendable, Identifiable {
    public var number: Int
    public var utterance: Utterance

    public var id: Int { number }

    public init(number: Int, utterance: Utterance) {
        self.number = number
        self.utterance = utterance
    }
}

public enum LineNumbering {
    /// 届いた順に番号を振る（会議中の文字起こし）
    public static func inOrder(_ utterances: [Utterance]) -> [NumberedLine] {
        utterances.enumerated().map { NumberedLine(number: $0.offset + 1, utterance: $0.element) }
    }

    public static func numbered(_ utterances: [Utterance]) -> [NumberedLine] {
        utterances.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .enumerated()
            .map { NumberedLine(number: $0.offset + 1, utterance: $0.element.element) }
    }

    public static func line(_ line: NumberedLine, naming: SpeakerNaming, names: SpeakerNames) -> String {
        let label = line.utterance.speaker
        let speaker = Self.speaker(label, naming: naming, names: names)
        let text = line.utterance.text.components(separatedBy: .newlines).joined(separator: " ")
        return "[#\(line.number) \(clock(line.utterance.start))] \(speaker): \(text)"
    }

    /// 行の頭の話者。名前があれば「相手 1（佐藤）」。自分の話者は設定の名前（「自分（清野）」「話者 2（清野）」）
    static func speaker(_ label: SpeakerLabel, naming: SpeakerNaming, names: SpeakerNames) -> String {
        let base = label.name(naming)
        let name = names.isSelf(label) ? names.selfDisplayName : names.names[label]
        guard let name, name != base else { return base }
        return "\(base)（\(name)）"
    }

    public static func render(_ lines: [NumberedLine], naming: SpeakerNaming, names: SpeakerNames) -> String {
        lines.map { line($0, naming: naming, names: names) }.joined(separator: "\n")
    }

    public static func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}

/// プロンプトに入れる文の整え
public enum PromptText {
    /// 1 行に収める（改行を空白に）
    public static func flatten(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    public static func period(startedAt: Date, endedAt: Date?, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func stamp(_ date: Date, withDate: Bool) -> String {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            guard withDate else { return time }
            return String(format: "%04d-%02d-%02d ", c.year ?? 0, c.month ?? 0, c.day ?? 0) + time
        }
        let start = stamp(startedAt, withDate: true)
        guard let endedAt else { return start }
        return "\(start)〜\(stamp(endedAt, withDate: !calendar.isDate(startedAt, inSameDayAs: endedAt)))"
    }

    /// `<name>` と `</name>` で囲む。中の `<` と `>` は全角にして、中から囲みを閉じる・別の囲みを開く印を作れないようにする
    /// （消すだけでは `</trans</transcript>cript>` や大文字・空白の変種が残る）
    static func fence(_ name: String, _ text: String) -> String {
        "<\(name)>\n\(neutralize(text))\n</\(name)>"
    }

    static func neutralize(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "＜").replacingOccurrences(of: ">", with: "＞")
    }
}

public enum MeetingDeleteRefusal: Error, Equatable, Sendable {
    case trashUnavailable
}

/// 会議の画面に出すもの（番号つきの文字起こしの行）
public struct MeetingDetailData: Equatable, Sendable {
    public var meetingID: String
    public var lines: [NumberedLine]
    public var naming: SpeakerNaming
    public var names: SpeakerNames
    public var language: MeetingLanguage
    public var translates: Bool
    public var translations: [UUID: String]
    public var editedLines: Set<UUID>
    public var unanchoredEdits: Int
    public var editsUpdatedAt: Date?

    public init(
        meetingID: String, lines: [NumberedLine], naming: SpeakerNaming, names: SpeakerNames = SpeakerNames(),
        language: MeetingLanguage = .japanese, translates: Bool = false, translations: [UUID: String] = [:],
        editedLines: Set<UUID> = [], unanchoredEdits: Int = 0, editsUpdatedAt: Date? = nil
    ) {
        self.meetingID = meetingID
        self.lines = lines
        self.naming = naming
        self.names = names
        self.language = language
        self.translates = translates
        self.translations = translations
        self.editedLines = editedLines
        self.unanchoredEdits = unanchoredEdits
        self.editsUpdatedAt = editsUpdatedAt
    }

    public var chatBasis: ChatBasis {
        ChatBasis(source: naming == .final ? .final : .live)
    }
}
