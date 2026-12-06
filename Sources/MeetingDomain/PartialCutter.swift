import Foundation

public struct PartialCut: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
}

public struct PartialCutter: Equatable, Sendable {
    public static let quietSeconds = 0.8
    public static let maxCharacters = 100
    public static let minCharacters = 8

    public private(set) var committed = ""
    public private(set) var shown = ""
    public private(set) var changedAt = 0.0
    public private(set) var shownSince: Double?
    public private(set) var lastCutEnd: Double?

    public init() {}

    public mutating func partial(_ text: String, at now: Double) -> PartialCut? {
        let rest = Self.remainder(of: text, after: committed)
        if rest != shown {
            shown = rest
            changedAt = now
            if shownSince == nil, !rest.isEmpty { shownSince = now }
        }
        guard Self.weight(shown) >= Self.maxCharacters else { return nil }
        return cut(at: now, upTo: Self.boundary(in: shown))
    }

    public mutating func tick(at now: Double) -> PartialCut? {
        guard Self.weight(shown) >= Self.minCharacters, now - changedAt >= Self.quietSeconds else { return nil }
        return cut(at: now, upTo: shown.endIndex)
    }

    public mutating func final(_ text: String) -> (text: String, start: Double?) {
        let rest = Self.remainder(of: text, after: committed)
        let start = committed.isEmpty ? nil : lastCutEnd
        self = PartialCutter()
        return (rest, start)
    }

    private mutating func cut(at now: Double, upTo end: String.Index) -> PartialCut? {
        let piece = String(shown[..<end]).trimmingCharacters(in: .whitespaces)
        guard Self.weight(piece) > 0 else { return nil }
        let start = lastCutEnd ?? shownSince ?? now
        committed += String(shown[..<end])
        shown = String(shown[end...]).trimmingCharacters(in: .whitespaces)
        shownSince = shown.isEmpty ? nil : now
        lastCutEnd = now
        return PartialCut(text: piece, start: min(start, now), end: now)
    }

    static func isSignificant(_ c: Character) -> Bool {
        !c.isWhitespace && !c.isPunctuation
    }

    public static func weight(_ text: String) -> Int {
        text.reduce(0) { $0 + (isSignificant($1) ? 1 : 0) }
    }

    static func remainder(of text: String, after committed: String) -> String {
        var need = weight(committed)
        var index = text.startIndex
        while need > 0, index < text.endIndex {
            if isSignificant(text[index]) { need -= 1 }
            index = text.index(after: index)
        }
        var rest = text[index...]
        while let first = rest.first, !isSignificant(first) { rest = rest.dropFirst() }
        return String(rest)
    }

    static func boundary(in text: String) -> String.Index {
        var count = 0
        var last: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            if isSignificant(c) { count += 1 }
            let next = text.index(after: index)
            if !isSignificant(c), count >= minCharacters { last = next }
            if count >= maxCharacters { return last ?? next }
            index = next
        }
        return last ?? text.endIndex
    }
}
