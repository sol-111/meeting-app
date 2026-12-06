import Foundation

public enum WebVTT {
    public enum Failure: Error, Equatable, Sendable {
        case notWebVTT
        case badTimestamp(String)
    }

    public static func parse(_ text: String) throws -> [ReferenceUtterance] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("WEBVTT") else { throw Failure.notWebVTT }
        var result: [ReferenceUtterance] = []
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timing].components(separatedBy: "-->")
            guard parts.count == 2 else { throw Failure.badTimestamp(lines[timing]) }
            let start = try seconds(parts[0])
            let end = try seconds(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0])
            let body = lines[(timing + 1)...].joined(separator: "\n")
            let (speaker, content) = voice(body)
            guard !content.isEmpty else { continue }
            result.append(ReferenceUtterance(speaker: speaker, start: start, end: end, text: content))
        }
        return result
    }

    static func seconds(_ raw: String) throws -> Double {
        let t = raw.trimmingCharacters(in: .whitespaces)
        let fields = t.split(separator: ":").map(String.init)
        guard (2...3).contains(fields.count), fields.allSatisfy({ $0.first.map { $0.isASCII && $0.isNumber } == true }),
              let last = Double(fields[fields.count - 1].replacingOccurrences(of: ",", with: ".")), last.isFinite else {
            throw Failure.badTimestamp(t)
        }
        let head = fields.dropLast().compactMap { UInt($0).map(Double.init) }
        guard head.count == fields.count - 1 else { throw Failure.badTimestamp(t) }
        return head.reduce(0) { $0 * 60 + $1 } * 60 + last
    }

    static func voice(_ body: String) -> (String, String) {
        var speaker = ""
        if let open = body.range(of: "<v "), let close = body.range(of: ">", range: open.upperBound..<body.endIndex) {
            speaker = String(body[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        let stripped = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return (speaker, stripped.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
