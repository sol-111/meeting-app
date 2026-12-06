import Foundation

/// 用語の辞書の 1 語（docs/decisions/2026-11-30_meeting-minutes.md「3. 用語の辞書」）。`term` が正しい表記、`variants` が誤りの形
public struct GlossaryEntry: Codable, Equatable, Sendable, Identifiable {
    public var term: String
    public var variants: [String]

    public var id: String { term }

    public init(term: String, variants: [String] = []) {
        self.term = term
        self.variants = variants
    }

    /// 語を整える（前後の空白を落とし、誤りの形から空・正しい表記と同じもの・重なりを外す）。語として使えなければ nil
    public static func normalized(term: String, variants: [String]) -> GlossaryEntry? {
        guard let term = Glossary.normalizeWord(term) else { return nil }
        var seen: Set<String> = [term]
        let kept = variants.compactMap(Glossary.normalizeWord).filter { seen.insert($0).inserted }
        return GlossaryEntry(term: term, variants: kept)
    }
}

/// 辞書のどの欄か（全体か、タグごと）
public enum GlossaryScope: Hashable, Sendable {
    case global
    case tag(String)
}

/// 用語の辞書（置き場の `glossary.json`）。全体の語と、タグごとの語を持つ
public struct Glossary: Equatable, Sendable {
    public var global: [GlossaryEntry]
    public var tags: [String: [GlossaryEntry]]
    /// 読めずに飛ばした語（JSON のまま）。書くときに元の欄へ戻す（手で書いた語を、画面から 1 語直しただけで消さないように）
    var unreadable = GlossaryLeftovers()

    /// 1 語の長さの上限（文字）
    public static let maxWordLength = 60
    /// ① の認識に渡す語の数の上限
    public static let recognitionLimit = 100

    public init(global: [GlossaryEntry] = [], tags: [String: [GlossaryEntry]] = [:]) {
        self.global = global
        self.tags = tags
    }

    public var isEmpty: Bool { global.isEmpty && tags.values.allSatisfy(\.isEmpty) }

    /// 語を整える。空・長すぎる・改行や制御文字を含む・結合文字で始まる（前の字とくっついて置き換えの結果が変わる）ものは nil
    public static func normalizeWord(_ text: String) -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, word.count <= maxWordLength else { return nil }
        guard !word.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        guard let first = word.unicodeScalars.first, !CharacterSet.nonBaseCharacters.contains(first) else { return nil }
        return word
    }

    /// 誤りの形の入力（読点・カンマ・改行で区切る）を並びにする
    public static func parseVariants(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "、,，\n")).compactMap(normalizeWord)
    }

    public func entries(in scope: GlossaryScope) -> [GlossaryEntry] {
        switch scope {
        case .global: global
        case let .tag(name): tags[name] ?? []
        }
    }

    /// 会議に効かせる語（全体のあとに、付けたタグの順）。同じ表記の語は 1 つにまとめ、誤りの形を合わせる
    public func entries(for meetingTags: [String]) -> [GlossaryEntry] {
        Self.merged(global + meetingTags.flatMap { tags[$0] ?? [] })
    }

    /// Ask の指示・① の認識に渡す、正しい表記の一覧
    public func terms(for meetingTags: [String]) -> [String] {
        entries(for: meetingTags).map(\.term)
    }

    /// 語を足す・直す。`replacing` に前の表記を渡すと、その語を置き換える（同じ表記の語があれば誤りの形を合わせる）。
    /// 表記の揺れ（大文字小文字・全角半角・ひらがなとカタカナ・空白）だけが違う既存の語があれば、その表記にまとめる
    public func upserting(_ entry: GlossaryEntry, in scope: GlossaryScope, replacing previous: String? = nil) -> Glossary {
        var list = entries(in: scope)
        var entry = entry
        if let same = GlossaryTermMatch.existing(for: entry.term, in: list, excluding: previous), same.term != entry.term {
            entry = GlossaryEntry.normalized(term: same.term, variants: entry.variants) ?? entry
        }
        // 新しく足す語が既にあれば、前からある誤りの形を前に残して足す
        var previous = previous
        if previous == nil, let current = list.first(where: { $0.term == entry.term }) {
            entry = GlossaryEntry.normalized(term: entry.term, variants: current.variants + entry.variants) ?? entry
            previous = entry.term
        }
        let index = list.firstIndex { $0.term == (previous ?? entry.term) }
        if let previous { list.removeAll { $0.term == previous } }
        if let index {
            list.insert(entry, at: min(index, list.count))
        } else {
            list.append(entry)
        }
        return replacing(Self.merged(list), in: scope)
    }

    /// 語を別の欄へ移す（移す先に同じ表記の語があれば誤りの形を合わせる）。無い語・同じ欄なら変えない
    public func moving(_ term: String, from: GlossaryScope, to: GlossaryScope) -> Glossary {
        guard from != to, let entry = entries(in: from).first(where: { $0.term == term }) else { return self }
        let target = entries(in: to).first { $0.term == term }
        let merged = target.flatMap { GlossaryEntry.normalized(term: term, variants: $0.variants + entry.variants) } ?? entry
        return removing(term, in: from).upserting(merged, in: to, replacing: target == nil ? nil : term)
    }

    /// 前の辞書に戻す（元に戻す）。読めずに飛ばした語は今のものを残す
    public func restoring(_ previous: Glossary) -> Glossary {
        var next = previous
        next.unreadable = unreadable
        return next
    }

    public func removing(_ term: String, in scope: GlossaryScope) -> Glossary {
        replacing(entries(in: scope).filter { $0.term != term }, in: scope)
    }

    private func replacing(_ list: [GlossaryEntry], in scope: GlossaryScope) -> Glossary {
        var next = self
        switch scope {
        case .global:
            next.global = list
        case let .tag(name):
            next.tags[name] = list.isEmpty ? nil : list
        }
        return next
    }

    /// 同じ表記の語を最初の位置にまとめる
    static func merged(_ entries: [GlossaryEntry]) -> [GlossaryEntry] {
        var result: [GlossaryEntry] = []
        var index: [String: Int] = [:]
        for entry in entries {
            if let at = index[entry.term] {
                let current = result[at]
                result[at] = GlossaryEntry.normalized(term: current.term, variants: current.variants + entry.variants) ?? current
            } else {
                index[entry.term] = result.count
                result.append(entry)
            }
        }
        return result
    }

    // MARK: - 置き場

    /// 書く。読めずに飛ばした語は、元の欄（全体・そのタグ）の最後に JSON のまま戻す
    public static func encode(_ glossary: Glossary) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let leftovers = glossary.unreadable
        var tags: [String: [JSONValue]] = leftovers.tags
        for (name, entries) in glossary.tags {
            tags[name] = (try entries.map(JSONValue.init(encoding:))) + (leftovers.tags[name] ?? [])
        }
        let file = RawOut(global: (try glossary.global.map(JSONValue.init(encoding:))) + leftovers.global, tags: tags)
        return try encoder.encode(file)
    }

    private struct RawOut: Encodable {
        var global: [JSONValue]
        var tags: [String: [JSONValue]]
    }

    /// 読んだ辞書と、落とした語の数（呼ぶ側がログに残す）。外から読む値なので、欄が無ければ空、形の合わない語・使えない語と
    /// タグは落とし、語を整え直す。JSON として読めなければ投げる
    public static func decode(_ data: Data) throws -> (glossary: Glossary, dropped: Int) {
        let raw = try JSONDecoder().decode(RawFile.self, from: data)
        var dropped = 0
        var leftovers = GlossaryLeftovers()
        func clean(_ items: [JSONValue], keep: (JSONValue) -> Void) -> [GlossaryEntry] {
            let entries = items.compactMap { item -> GlossaryEntry? in
                guard let value = try? item.decoded(as: RawEntry.self),
                      let entry = GlossaryEntry.normalized(term: value.term, variants: value.variants ?? []) else {
                    dropped += 1
                    keep(item)
                    return nil
                }
                return entry
            }
            return merged(entries)
        }
        var tags: [String: [GlossaryEntry]] = [:]
        for (name, items) in raw.tags ?? [:] {
            guard let tag = MeetingTags.normalize(name) else {
                dropped += items.count
                leftovers.tags[name, default: []] += items
                continue
            }
            let list = merged((tags[tag] ?? []) + clean(items) { leftovers.tags[name, default: []].append($0) })
            if !list.isEmpty { tags[tag] = list }
        }
        let global = clean(raw.global ?? []) { leftovers.global.append($0) }
        var glossary = Glossary(global: global, tags: tags)
        glossary.unreadable = leftovers
        return (glossary, dropped)
    }

    private struct RawFile: Decodable {
        var global: [JSONValue]?
        var tags: [String: [JSONValue]]?
    }

    private struct RawEntry: Decodable {
        var term: String
        var variants: [String]?
    }
}

/// 辞書の読めなかった語（JSON のまま。欄ごと）
struct GlossaryLeftovers: Equatable, Sendable {
    var global: [JSONValue] = []
    /// タグの名前（使えない名前も、書かれていたまま）ごと
    var tags: [String: [JSONValue]] = [:]
}

/// 形を問わない JSON の値（読めなかった語をそのまま書き戻すため）
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(b): try c.encode(b)
        case let .number(n): try c.encode(n)
        case let .string(s): try c.encode(s)
        case let .array(a): try c.encode(a)
        case let .object(o): try c.encode(o)
        }
    }

    init<T: Encodable>(encoding value: T) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    func decoded<T: Decodable>(as type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
    }
}
