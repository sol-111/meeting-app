import Foundation
import MeetingDomain
import TranscriptDomain

/// 会議の置き場を読む口（書く口は持たない）。中身は meeting-mcp が `MeetingStore` で組み立て、テストは手で作る
public struct MeetingArchive: Sendable {
    public var meetings: @Sendable () -> [MeetingSummary]
    /// 文字起こしの JSONL（確定版か会議中のもの）。無ければ nil
    public var transcript: @Sendable (_ id: String, _ source: TranscriptSource) throws -> String?
    public var glossary: @Sendable () -> Glossary
    public var transcriptEdits: @Sendable (_ id: String) throws -> TranscriptEdits
    public var timeZone: TimeZone

    public init(
        meetings: @escaping @Sendable () -> [MeetingSummary],
        transcript: @escaping @Sendable (_ id: String, _ source: TranscriptSource) throws -> String?,
        glossary: @escaping @Sendable () -> Glossary,
        transcriptEdits: @escaping @Sendable (_ id: String) throws -> TranscriptEdits = { _ in TranscriptEdits() },
        timeZone: TimeZone = .current
    ) {
        self.meetings = meetings
        self.transcript = transcript
        self.glossary = glossary
        self.transcriptEdits = transcriptEdits
        self.timeZone = timeZone
    }
}

/// 録音中に書きかけの行があっても、読める行だけを使う
public enum TranscriptReading {
    public struct Result: Equatable, Sendable {
        public var utterances: [Utterance]
        public var skipped: Int
    }

    public static func parse(_ text: String) -> Result {
        let decoder = JSONDecoder()
        var utterances: [Utterance] = []
        var skipped = 0
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            do {
                utterances.append(try decoder.decode(Utterance.self, from: Data(line.utf8)))
            } catch {
                skipped += 1
            }
        }
        return Result(utterances: utterances, skipped: skipped)
    }
}
