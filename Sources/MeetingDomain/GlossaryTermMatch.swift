import Foundation

/// 正しい表記の欄に出す、辞書の中の近い語
public struct GlossaryTermSuggestion: Equatable, Sendable {
    public enum Kind: Int, Comparable, Sendable {
        /// 表記の揺れ（大文字小文字・全角半角・ひらがなとカタカナ・空白）を除けば同じ
        case same
        /// 打った字がその語の誤りの形
        case variant
        /// 打った字で始まる
        case prefix
        /// 打った字を含む
        case contains

        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var term: String
    public var variantCount: Int
    public var kind: Kind

    public init(term: String, variantCount: Int, kind: Kind) {
        self.term = term
        self.variantCount = variantCount
        self.kind = kind
    }
}

/// 保存するとどうなるか（既存の語に足す／新しい語）
public enum GlossarySaveOutcome: Equatable, Sendable {
    case new
    /// 既存の語 `term` に誤りの形を足す（`before` → `after` 個）
    case merge(term: String, before: Int, after: Int)
}

/// 正しい表記の欄で、辞書の中の語を探す。表記の揺れを除いた鍵で比べる
public enum GlossaryTermMatch {
    public static let suggestionLimit = 6

    /// 比べる鍵（互換文字を揃えて全角英数を半角に・半角カナを全角に、小文字、ひらがなをカタカナに、空白を除く）
    public static func key(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        let katakana = folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
        return String(katakana.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.map(Character.init))
    }

    /// 打った字に近い語（揺れを除いて同じ → 誤りの形と同じ → 前方一致 → 部分一致。同じ順位は辞書の順）
    public static func suggestions(for text: String, in entries: [GlossaryEntry], limit: Int = suggestionLimit) -> [GlossaryTermSuggestion] {
        let typed = key(text)
        guard !typed.isEmpty else { return [] }
        let ranked = entries.enumerated().compactMap { offset, entry -> (GlossaryTermSuggestion.Kind, Int, GlossaryEntry)? in
            let term = key(entry.term)
            let kind: GlossaryTermSuggestion.Kind? =
                if term == typed { .same }
                else if entry.variants.contains(where: { key($0) == typed }) { .variant }
                else if term.hasPrefix(typed) { .prefix }
                else if term.contains(typed) { .contains }
                else { nil }
            return kind.map { ($0, offset, entry) }
        }
        return ranked
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .prefix(limit)
            .map { GlossaryTermSuggestion(term: $0.2.term, variantCount: $0.2.variants.count, kind: $0.0) }
    }

    /// 揺れを除いて同じ表記の既存の語（`excluding` は直している語の前の表記。自分自身には当てない）
    public static func existing(for text: String, in entries: [GlossaryEntry], excluding previous: String? = nil) -> GlossaryEntry? {
        let typed = key(text)
        guard !typed.isEmpty else { return nil }
        return entries.first { $0.term != previous && key($0.term) == typed }
    }

    /// 保存するとどうなるか。表記が使えなければ nil
    public static func outcome(term: String, variants: [String], in entries: [GlossaryEntry], editing previous: String? = nil) -> GlossarySaveOutcome? {
        guard Glossary.normalizeWord(term) != nil else { return nil }
        guard let target = existing(for: term, in: entries, excluding: previous) else { return .new }
        let own = previous.flatMap { name in entries.first { $0.term == name } }?.variants ?? []
        let after = GlossaryEntry.normalized(term: target.term, variants: target.variants + own + variants)?.variants.count ?? target.variants.count
        return .merge(term: target.term, before: target.variants.count, after: after)
    }
}
