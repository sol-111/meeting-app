import Foundation

public enum TimedParagraphs {
    public static let seconds: Double = 30

    static var specialToken: Regex<Substring> { /<\|[^|]*\|>/ }

    public static func format(_ pieces: [(start: Double, text: String)], seconds: Double = seconds) -> String {
        var paragraphs: [String] = []
        var current: [String] = []
        var start: Double?
        for piece in pieces.sorted(by: { $0.start < $1.start }) {
            let text = piece.text.replacing(specialToken, with: "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !text.isEmpty else { continue }
            let begin = start ?? piece.start
            start = begin
            current.append(text)
            if piece.start - begin >= seconds {
                paragraphs.append("[\(clock(begin))] \(current.joined(separator: " "))")
                current = []
                start = nil
            }
        }
        if let start, !current.isEmpty {
            paragraphs.append("[\(clock(start))] \(current.joined(separator: " "))")
        }
        return paragraphs.isEmpty ? "" : paragraphs.joined(separator: "\n\n") + "\n"
    }

    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
    }
}
