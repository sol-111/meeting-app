import Foundation
import TranscriptDomain

extension MeetingLanguage {
    public var translationTarget: MeetingLanguage {
        switch self {
        case .japanese: .english
        case .english: .japanese
        }
    }

    public var writingRule: String? {
        switch self {
        case .japanese: nil
        case .english: "日本語で書く。固有名詞は原文のまま。"
        }
    }

    public var writingRuleLine: String {
        writingRule.map { "\n- \($0)" } ?? ""
    }
}

public enum TranslationReadiness: Equatable, Sendable {
    case installed
    case needsDownload
    case unsupported
}

public enum TranslationFailure: Error, Equatable, Sendable {
    case notInstalled
    case unsupported
    case failed
    case cancelled
    case notFound
    case write
}

public struct TranslatedLine: Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String

    public init(id: UUID, text: String) {
        self.id = id
        self.text = text
    }
}

public enum TranslationLog {
    public static func line(_ translated: TranslatedLine) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(translated), as: UTF8.self)
    }

    public static func parse(_ text: String) -> (translations: [UUID: String], dropped: Int) {
        let decoder = JSONDecoder()
        var translations: [UUID: String] = [:]
        var dropped = 0
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            do {
                let translated = try decoder.decode(TranslatedLine.self, from: Data(line.utf8))
                translations[translated.id] = translated.text
            } catch {
                dropped += 1
            }
        }
        return (translations, dropped)
    }

    public static func missing(_ utterances: [Utterance], translated: [UUID: String]) -> [Utterance] {
        utterances.filter { translated[$0.id] == nil && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public static func pair(_ utterances: [Utterance], _ texts: [String]) -> [TranslatedLine] {
        zip(utterances, texts).map { TranslatedLine(id: $0.id, text: $1) }
    }
}

extension TranscriptSource {
    public var translationFile: MeetingFile {
        switch self {
        case .final: .translation
        case .live: .liveTranslation
        }
    }
}
