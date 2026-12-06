import Foundation

/// 横断検索で絞る期間（今から何日前までに始まった会議か）
public enum SearchPeriod: String, CaseIterable, Sendable {
    case all
    case week
    case month
    case quarter
    case year

    public var days: Int? {
        switch self {
        case .all: nil
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .year: 365
        }
    }
}

/// 横断検索の条件（docs/decisions/2026-11-30_meeting-minutes.md「横断検索」）
public struct MeetingSearchQuery: Equatable, Sendable {
    /// 探す語（空白で区切った語はすべて同じ会議に当たるものを出す）
    public var text: String
    /// 絞るタグ（nil なら絞らない）
    public var tag: String?
    public var period: SearchPeriod

    public init(text: String = "", tag: String? = nil, period: SearchPeriod = .all) {
        self.text = text
        self.tag = tag
        self.period = period
    }

    /// 語も絞り込みも無い（検索していない）
    public var isEmpty: Bool { MeetingSearch.tokens(text).isEmpty && tag == nil && period == .all }
}

/// 探す対象の会議 1 つ。行は会議の画面と同じ番号（辞書で直したあとの文）
public struct MeetingSearchDocument: Equatable, Sendable {
    public var meetingID: String
    public var startedAt: Date
    public var tags: [String]
    public var lines: [NumberedLine]
    public var meetingTitle: String?

    public init(meetingID: String, startedAt: Date, tags: [String], lines: [NumberedLine], meetingTitle: String? = nil) {
        self.meetingID = meetingID
        self.startedAt = startedAt
        self.tags = tags
        self.lines = lines
        self.meetingTitle = MeetingTitle.normalize(meetingTitle)
    }
}

/// 当たった所の 1 行
public struct SearchSnippet: Equatable, Hashable, Sendable {
    public var text: String
    /// 開く文字起こしの行（会議の題で当たったときは nil）
    public var line: Int?

    public init(text: String, line: Int?) {
        self.text = text
        self.line = line
    }
}

/// 当たった会議 1 つ
public struct MeetingSearchHit: Equatable, Sendable, Identifiable {
    public var meetingID: String
    public var startedAt: Date
    /// 会議の題（無ければ nil）
    public var title: String?
    public var snippets: [SearchSnippet]

    public var id: String { meetingID }

    public init(meetingID: String, startedAt: Date, title: String?, snippets: [SearchSnippet]) {
        self.meetingID = meetingID
        self.startedAt = startedAt
        self.title = title
        self.snippets = snippets
    }
}

/// 会議の題と文字起こしの全文から会議を探す（Claude は使わない）。大文字・小文字と全角・半角を揃えて比べ、
/// 辞書の誤りの形で探したときは正しい表記でも当てる（文字起こしは辞書で直してあるため）
public enum MeetingSearch {
    /// 1 会議に見せる当たった行の数
    public static let maxSnippets = 2
    /// 当たった行を切り出す長さ（字）
    public static let snippetLength = 80
    /// 当たった所の前に残す字の数
    static let leadingContext = 20

    /// 比べる形（大文字・小文字、全角・半角を揃える）
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    /// 探す語（揃えてから空白で区切る。重なりは除く）
    public static func tokens(_ text: String) -> [String] {
        var seen = Set<String>()
        return normalize(text).split(whereSeparator: \.isWhitespace).map(String.init).filter { seen.insert($0).inserted }
    }

    /// 1 つの語で探す形。その語と、辞書でその語を誤りの形（か正しい表記）に持つ語の正しい表記
    public static func needles(_ token: String, glossary: [GlossaryEntry]) -> [String] {
        var result = [token]
        for entry in glossary where entry.variants.contains(where: { normalize($0) == token }) {
            let term = normalize(entry.term)
            if !term.isEmpty, !result.contains(term) { result.append(term) }
        }
        return result
    }

    /// タグと期間の絞り込みに通るか
    public static func passes(_ query: MeetingSearchQuery, tags: [String], startedAt: Date, now: Date) -> Bool {
        if let tag = query.tag, !tags.contains(tag) { return false }
        if let days = query.period.days, startedAt < now.addingTimeInterval(-Double(days) * 86_400) { return false }
        return true
    }

    /// 探す所 1 つ（会議の題、文字起こしの行）
    struct Field: Sendable {
        var text: String
        var normalized: String
        var line: Int?
    }

    /// 前もって揃えた会議（検索のたびに揃え直さない）
    public struct Indexed: Sendable {
        public let document: MeetingSearchDocument
        let fields: [Field]

        public init(_ document: MeetingSearchDocument) {
            self.document = document
            var fields: [Field] = []
            func add(_ raw: String, line: Int?) {
                let text = PromptText.flatten(raw)
                guard !text.isEmpty else { return }
                fields.append(Field(text: text, normalized: MeetingSearch.normalize(text), line: line))
            }
            if let title = document.meetingTitle { add(title, line: nil) }
            for line in document.lines { add(line.utterance.text, line: line.number) }
            self.fields = fields
        }
    }

    /// 探す。当たった会議を新しい順に並べ、当たった行を `maxSnippets` まで付ける。
    /// 語が無く絞り込みだけなら、絞り込みに通る会議を当たった行なしで返す
    public static func search(_ query: MeetingSearchQuery, in documents: [Indexed], glossary: Glossary, now: Date) -> [MeetingSearchHit] {
        let tokens = tokens(query.text)
        guard !query.isEmpty else { return [] }
        let hits: [MeetingSearchHit] = documents.compactMap { indexed in
            let doc = indexed.document
            guard passes(query, tags: doc.tags, startedAt: doc.startedAt, now: now) else { return nil }
            let title = doc.meetingTitle
            guard !tokens.isEmpty else { return MeetingSearchHit(meetingID: doc.meetingID, startedAt: doc.startedAt, title: title, snippets: []) }
            let entries = glossary.entries(for: doc.tags)
            let groups = tokens.map { needles($0, glossary: entries) }
            let found = groups.allSatisfy { needles in indexed.fields.contains { field in needles.contains(where: field.normalized.contains) } }
            guard found else { return nil }
            var snippets: [SearchSnippet] = []
            for field in indexed.fields {
                guard snippets.count < maxSnippets else { break }
                let matched = groups.lazy.flatMap { $0 }.first(where: field.normalized.contains)
                guard let matched else { continue }
                snippets.append(SearchSnippet(text: excerpt(field.text, around: matched), line: field.line))
            }
            return MeetingSearchHit(meetingID: doc.meetingID, startedAt: doc.startedAt, title: title, snippets: snippets)
        }
        return hits.sorted { ($0.startedAt, $0.meetingID) > ($1.startedAt, $1.meetingID) }
    }

    /// 長い行を、当たった所の前後で `snippetLength` 字に切る（切ったら端に … を付ける）
    public static func excerpt(_ text: String, around needle: String) -> String {
        let chars = Array(text)
        guard chars.count > snippetLength else { return text }
        let span = max(1, needle.count) * 2 + 2
        let at = chars.indices.first { i in normalize(String(chars[i..<min(chars.count, i + span)])).hasPrefix(needle) } ?? 0
        let start = max(0, min(at - leadingContext, chars.count - snippetLength))
        let end = min(chars.count, start + snippetLength)
        return (start > 0 ? "…" : "") + String(chars[start..<end]) + (end < chars.count ? "…" : "")
    }
}
