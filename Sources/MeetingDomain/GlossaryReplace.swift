import Foundation
import TranscriptDomain

/// 誤りの形を正しい表記に置き換える（docs/decisions/2026-11-30_meeting-minutes.md「3. 用語の辞書」）。
///
/// - 長い誤りの形を先に当てる。同じ長さなら辞書の順（全体・タグの順）
/// - 正しい表記がすでに書かれている所（どの語の表記でも）に重なる置き換えはしない。ただし、表記を中にすっぽり含む、
///   それより長い誤りの形は置き換える（語「Claude」があっても、誤りの形「Claude コード」→「Claude Code」は効く）
/// - 置き換えた結果に、また誤りの形が現れなくなるまで繰り返す（上限 `maxPasses` 回）。置き換えた結果をもう一度通しても変わらない
/// - 単語の途中は置き換えない。日本語は空白で語を区切らないので、境は字の種類で決める。誤りの形の端の字と、その外側の字が
///   どちらもラテン文字・数字（全角を含む）か、どちらもカタカナ（長音符・半角を含む）なら、語の途中とみなす。
///   ひらがな・漢字・記号・空白は境を問わない（「日新食品」の「日新」も置き換える）
/// - 大文字と小文字は区別する（字が一致する所だけ）
public struct GlossaryReplace: Sendable {
    private struct Rule: Sendable {
        var variant: [Character]
        var term: String
    }

    private let rules: [Rule]
    private let terms: [[Character]]

    public init(_ entries: [GlossaryEntry]) {
        var seen = Set<String>()
        var rules: [Rule] = []
        for entry in entries {
            for variant in entry.variants where variant != entry.term && !variant.isEmpty && seen.insert(variant).inserted {
                rules.append(Rule(variant: Array(variant), term: entry.term))
            }
        }
        self.rules = rules.enumerated()
            .sorted { ($1.element.variant.count, $0.offset) < ($0.element.variant.count, $1.offset) }
            .map(\.element)
        terms = Set(entries.map(\.term)).filter { !$0.isEmpty }.map { Array($0) }
    }

    public var isEmpty: Bool { rules.isEmpty }

    /// 繰り返す回数の上限（置き換えた表記を含む、より長い誤りの形が続くとき）
    static let maxPasses = 8

    public func apply(_ text: String) -> String {
        guard !rules.isEmpty, !text.isEmpty else { return text }
        var current = text
        for _ in 0..<Self.maxPasses {
            let next = pass(current)
            if next == current { break }
            current = next
        }
        return current
    }

    private func pass(_ text: String) -> String {
        let chars = Array(text)
        let spans = termSpans(chars)
        var result = ""
        var i = 0
        while i < chars.count {
            if let rule = rules.first(where: { matches($0.variant, at: i, in: chars, spans: spans) }) {
                result += rule.term
                i += rule.variant.count
            } else {
                result.append(chars[i])
                i += 1
            }
        }
        return result
    }

    public func apply(_ utterance: Utterance) -> Utterance {
        var copy = utterance
        copy.text = apply(utterance.text)
        return copy
    }

    public func apply(_ utterances: [Utterance]) -> [Utterance] {
        isEmpty ? utterances : utterances.map(apply)
    }

    /// 正しい表記が書かれている所（始まりと終わり）
    private func termSpans(_ chars: [Character]) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        for term in terms where term.count <= chars.count {
            for start in 0...(chars.count - term.count) where chars[start..<(start + term.count)].elementsEqual(term) {
                spans.append(start..<(start + term.count))
            }
        }
        return spans
    }

    private func matches(_ variant: [Character], at i: Int, in chars: [Character], spans: [Range<Int>]) -> Bool {
        let end = i + variant.count
        guard end <= chars.count, chars[i..<end].elementsEqual(variant) else { return false }
        let match = i..<end
        // 表記に重なるなら、その表記を中に含み、それより長いときだけ置き換える
        guard spans.allSatisfy({ !$0.overlaps(match) || (match.contains($0.lowerBound) && $0.upperBound <= end && $0.count < match.count) }) else {
            return false
        }
        if i > 0, let first = variant.first, Self.joins(chars[i - 1], first) { return false }
        if end < chars.count, let last = variant.last, Self.joins(last, chars[end]) { return false }
        return true
    }

    /// 字の種類（語の境を決めるため）
    enum WordClass: Equatable {
        case latin
        case katakana
        case other
    }

    /// 2 つの字が並ぶと 1 つの語の中になるか
    static func joins(_ a: Character, _ b: Character) -> Bool {
        let kind = wordClass(a)
        return kind != .other && kind == wordClass(b)
    }

    static func wordClass(_ character: Character) -> WordClass {
        guard let scalar = character.unicodeScalars.first?.value else { return .other }
        switch scalar {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F,
             0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return .latin
        case 0x30A1...0x30FA, 0x30FC...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F:
            return .katakana
        default:
            return .other
        }
    }
}
