import Foundation

public struct ReferenceUtterance: Codable, Sendable, Equatable {
    public var speaker: String
    public var start: Double
    public var end: Double
    public var text: String

    public init(speaker: String, start: Double, end: Double, text: String) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct SpeakerSegment: Sendable, Equatable {
    public var speaker: String
    public var start: Double
    public var end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }

    func overlap(_ start: Double, _ end: Double) -> Double {
        max(0, min(self.end, end) - max(self.start, start))
    }
}

public enum CharacterErrorRate {
    public struct Result: Sendable, Equatable {
        public var edits: Int
        public var referenceLength: Int
        public var rate: Double { referenceLength == 0 ? (edits == 0 ? 0 : 1) : Double(edits) / Double(referenceLength) }
    }

    public static func normalize(_ text: String) -> String {
        let folded = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let dropped = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        return String(String.UnicodeScalarView(folded.lowercased().unicodeScalars.filter { !dropped.contains($0) }))
    }

    public static func compute(reference: String, hypothesis: String) -> Result {
        let r = Array(normalize(reference))
        let h = Array(normalize(hypothesis))
        if r.isEmpty { return Result(edits: h.count, referenceLength: 0) }
        if h.isEmpty { return Result(edits: r.count, referenceLength: r.count) }
        var previous = Array(0...h.count)
        var current = [Int](repeating: 0, count: h.count + 1)
        for i in 1...r.count {
            current[0] = i
            for j in 1...h.count {
                let cost = r[i - 1] == h[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return Result(edits: previous[h.count], referenceLength: r.count)
    }
}

public enum SpeakerAssignment {
    public static let nearestWithinSeconds = 1.0

    public static func assign(start: Double, end: Double, segments: [SpeakerSegment], previous: String? = nil) -> String? {
        var totals: [String: Double] = [:]
        var firstStart: [String: Double] = [:]
        for s in segments {
            let o = s.overlap(start, end)
            guard o > 0 else { continue }
            totals[s.speaker, default: 0] += o
            firstStart[s.speaker] = min(firstStart[s.speaker] ?? .infinity, s.start)
        }
        if let best = totals.values.max() {
            let tied = totals.filter { $0.value == best }.map(\.key)
            if tied.count == 1 { return tied[0] }
            if let previous, tied.contains(previous) { return previous }
            return tied.min { (firstStart[$0] ?? 0, $0) < (firstStart[$1] ?? 0, $1) }
        }
        let nearest = segments
            .map { s in (s.speaker, s.end <= start ? start - s.end : s.start - end) }
            .filter { $0.1 >= 0 && $0.1 <= nearestWithinSeconds }
            .min { ($0.1, $0.0) < ($1.1, $1.0) }
        return nearest?.0
    }
}

public enum DiarizationScoring {
    public struct Result: Sendable, Equatable {
        public var correct: Int
        public var total: Int
        public var mapping: [String: String]
        public var hypothesisSpeakers: Int
        public var accuracy: Double { total == 0 ? 0 : Double(correct) / Double(total) }
        public var errorRate: Double { 1 - accuracy }
    }

    public struct Outcome: Sendable, Equatable {
        public var assigned: String?
        public var predicted: String?
        public var correct: Bool
    }

    public static func score(reference: [ReferenceUtterance], hypothesis: [SpeakerSegment]) -> Result {
        let mapping = bestMapping(reference: reference, hypothesis: hypothesis)
        let correct = outcomes(reference: reference, hypothesis: hypothesis, mapping: mapping).count(where: \.correct)
        return Result(correct: correct, total: reference.count, mapping: mapping, hypothesisSpeakers: Set(hypothesis.map(\.speaker)).count)
    }

    public static func outcomes(reference: [ReferenceUtterance], hypothesis: [SpeakerSegment], mapping: [String: String]) -> [Outcome] {
        var previous: String?
        return reference.map { u in
            let assigned = SpeakerAssignment.assign(start: u.start, end: u.end, segments: hypothesis, previous: previous)
            previous = assigned
            let predicted = assigned.flatMap { mapping[$0] }
            return Outcome(assigned: assigned, predicted: predicted, correct: predicted == u.speaker)
        }
    }

    public static func ceiling(reference: [ReferenceUtterance]) -> Result {
        score(reference: reference, hypothesis: reference.map { SpeakerSegment(speaker: $0.speaker, start: $0.start, end: $0.end) })
    }

    static func bestMapping(reference: [ReferenceUtterance], hypothesis: [SpeakerSegment]) -> [String: String] {
        var overlap: [String: [String: Double]] = [:]
        for s in hypothesis {
            for u in reference {
                let o = s.overlap(u.start, u.end)
                if o > 0 { overlap[s.speaker, default: [:]][u.speaker, default: 0] += o }
            }
        }
        let pairs = overlap.flatMap { h, refs in refs.map { (h, $0.key, $0.value) } }
            .sorted { ($0.2, $1.0, $1.1) > ($1.2, $0.0, $0.1) }
        var mapping: [String: String] = [:]
        var usedReference = Set<String>()
        for (h, r, _) in pairs where mapping[h] == nil && !usedReference.contains(r) {
            mapping[h] = r
            usedReference.insert(r)
        }
        return mapping
    }
}

public enum DiarizationBreakdown {
    public struct Tally: Sendable, Equatable {
        public var label: String
        public var correct: Int
        public var total: Int
        public var errorRate: Double { total == 0 ? 0 : 1 - Double(correct) / Double(total) }

        public init(label: String, correct: Int = 0, total: Int = 0) {
            self.label = label
            self.correct = correct
            self.total = total
        }

        mutating func add(_ correct: Bool) {
            total += 1
            if correct { self.correct += 1 }
        }
    }

    public struct Report: Sendable, Equatable {
        public var bySpeaker: [Tally]
        public var byDuration: [Tally]
        public var byTurn: [Tally]
        public var byOverlap: [Tally]
        public var confusion: [[Int]]
        public var weightedErrorRate: Double
    }

    public static let durationEdges: [Double] = [1, 2, 5, 10]

    public static func analyze(reference: [ReferenceUtterance], hypothesis: [SpeakerSegment]) -> Report {
        let mapping = DiarizationScoring.bestMapping(reference: reference, hypothesis: hypothesis)
        let outcomes = DiarizationScoring.outcomes(reference: reference, hypothesis: hypothesis, mapping: mapping)
        let counts = Dictionary(grouping: reference, by: \.speaker).mapValues(\.count)
        let order = counts.keys.sorted { (counts[$1] ?? 0, $0) < (counts[$0] ?? 0, $1) }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })

        var bySpeaker = order.indices.map { Tally(label: "話者\($0 + 1)") }
        var byDuration = durationLabels.map { Tally(label: $0) }
        var byTurn = [Tally(label: "話者が替わった直後"), Tally(label: "同じ話者の続き")]
        var byOverlap = [Tally(label: "別の話者の発言と重なる"), Tally(label: "重ならない")]
        var confusion = [[Int]](repeating: [Int](repeating: 0, count: order.count + 2), count: order.count)
        var wrongSeconds = 0.0
        var totalSeconds = 0.0

        for (i, u) in reference.enumerated() {
            let o = outcomes[i]
            let duration = max(0, u.end - u.start)
            totalSeconds += duration
            if !o.correct { wrongSeconds += duration }
            guard let row = rank[u.speaker] else { continue }
            bySpeaker[row].add(o.correct)
            byDuration[durationEdges.firstIndex { duration < $0 } ?? durationEdges.count].add(o.correct)
            let changed = i == 0 || reference[i - 1].speaker != u.speaker
            byTurn[changed ? 0 : 1].add(o.correct)
            let overlapped = reference.contains { $0.speaker != u.speaker && min($0.end, u.end) - max($0.start, u.start) > 0 }
            byOverlap[overlapped ? 0 : 1].add(o.correct)
            let column = o.predicted.flatMap { rank[$0] } ?? (o.assigned == nil ? order.count + 1 : order.count)
            confusion[row][column] += 1
        }
        return Report(
            bySpeaker: bySpeaker, byDuration: byDuration, byTurn: byTurn, byOverlap: byOverlap, confusion: confusion,
            weightedErrorRate: totalSeconds == 0 ? 0 : wrongSeconds / totalSeconds
        )
    }

    static var durationLabels: [String] {
        var labels: [String] = []
        var lower: Double?
        for edge in durationEdges {
            labels.append(lower.map { "\(format($0))〜\(format(edge)) 秒" } ?? "\(format(edge)) 秒未満")
            lower = edge
        }
        labels.append("\(format(lower ?? 0)) 秒以上")
        return labels
    }

    static func format(_ seconds: Double) -> String {
        seconds == seconds.rounded() ? String(Int(seconds)) : String(seconds)
    }
}
