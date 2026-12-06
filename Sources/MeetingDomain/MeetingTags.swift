import Foundation

/// 会議のタグ（docs/decisions/2026-11-11_meeting-advisor.md「タグ」）。1 つの会議に複数付けられる。
/// タグは会議の置き場（`tags.json`）に持つ
public enum MeetingTags {
    /// タグの長さの上限（文字）
    public static let maxLength = 40

    /// 入力をタグの名前に整える（前後の空白を落とす）。空・長すぎる・改行やタブを含むものは nil
    public static func normalize(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxLength else { return nil }
        guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }

    /// 選べるタグ（作ったタグを名前の順に。重なりは 1 つにする）
    public static func available(custom: [String]) -> [String] {
        Set(custom).sorted()
    }

    /// 入力の候補を出す数
    public static let suggestionLimit = 8

    /// 入力に合う、まだ付けていないタグ。大文字・小文字を区別せず、前方一致を先に、次に部分一致（それぞれ選べるタグの順）。
    /// 入力が空ならまだ付けていないタグを先頭から出す
    public static func suggestions(_ text: String, available: [String], selected: [String], limit: Int = suggestionLimit) -> [String] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let open = available.filter { !selected.contains($0) }
        guard !query.isEmpty else { return Array(open.prefix(limit)) }
        let prefix = open.filter { $0.lowercased().hasPrefix(query) }
        let partial = open.filter { !$0.lowercased().hasPrefix(query) && $0.lowercased().contains(query) }
        return Array((prefix + partial).prefix(limit))
    }

    /// 入力の名前で作れるタグ（整えた名前が選べるタグに無いとき）。作れなければ nil
    public static func creatable(_ text: String, available: [String]) -> String? {
        guard let name = normalize(text), !available.contains(name) else { return nil }
        return name
    }

    /// タグを付け外しする（付けた順を保ち、付けるときは最後に足す）
    public static func toggled(_ tags: [String], _ tag: String) -> [String] {
        tags.contains(tag) ? tags.filter { $0 != tag } : tags + [tag]
    }

    /// 作ったタグに足す（同じ名前があればそのまま）。名前は整えてから渡す
    public static func adding(_ name: String, to custom: [String]) -> [String] {
        custom.contains(name) ? custom : custom + [name]
    }
}

/// 作ったタグの置き場（`tags.json`）の形。外から読む値なので、読むときに名前を整え直し、使えない名前と重複を落とす
public struct MeetingTagFile: Codable, Equatable, Sendable {
    public var tags: [String]

    public init(tags: [String]) {
        self.tags = tags
    }

    public static func encode(_ tags: [String]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(MeetingTagFile(tags: tags))
    }

    /// 読んだタグと、落とした数（呼ぶ側がログに残す）
    public static func decode(_ data: Data) throws -> (tags: [String], dropped: Int) {
        let file = try JSONDecoder().decode(MeetingTagFile.self, from: data)
        var seen = Set<String>()
        let tags = file.tags.compactMap(MeetingTags.normalize).filter { seen.insert($0).inserted }
        return (tags, file.tags.count - tags.count)
    }
}
