import Foundation

public struct TimeSpan: Sendable, Equatable, Codable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { max(0, end - start) }

    func overlap(_ other: TimeSpan) -> Double {
        max(0, min(end, other.end) - max(start, other.start))
    }
}

public enum SpeechChunking {
    public static let maxSpanSeconds = 28.0
    public static let maxGapSeconds = 2.0

    public static func chunks(_ spans: [TimeSpan], maxSpan: Double = maxSpanSeconds, maxGap: Double = maxGapSeconds) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in spans.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where span.end > span.start {
            if let last = result.last, span.start - last.end <= maxGap, max(last.end, span.end) - last.start <= maxSpan {
                result[result.count - 1].end = max(last.end, span.end)
            } else {
                result.append(span)
            }
        }
        return result
    }
}

public enum TranscriptDiarizationScoring {
    public struct Result: Sendable, Equatable {
        public var correct: Int
        public var total: Int
        public var wrongSeconds: Double
        public var totalSeconds: Double
        public var dropped: Int
        public var mixed: Int
        public var byDuration: [DiarizationBreakdown.Tally]
        public var hypothesisSpeakers: Int
        public var mixedLines: Int = 0
        public var wrongOrMixed: Int = 0

        public var errorRate: Double { total == 0 ? 0 : 1 - Double(correct) / Double(total) }
        public var weightedErrorRate: Double { totalSeconds == 0 ? 0 : wrongSeconds / totalSeconds }
        public var mixedRate: Double { total == 0 ? 0 : Double(mixedLines) / Double(total) }
        public var wrongOrMixedRate: Double { total == 0 ? 0 : Double(wrongOrMixed) / Double(total) }
    }

    public static let mixedWordThreshold = 3

    public struct Label: Sendable, Equatable {
        public var speaker: String
        public var purity: Double
    }

    public static func label(_ span: TimeSpan, reference: [ReferenceUtterance]) -> Label? {
        var totals: [String: Double] = [:]
        var firstStart: [String: Double] = [:]
        for u in reference {
            let o = span.overlap(TimeSpan(start: u.start, end: u.end))
            guard o > 0 else { continue }
            totals[u.speaker, default: 0] += o
            firstStart[u.speaker] = min(firstStart[u.speaker] ?? .infinity, u.start)
        }
        let sum = totals.values.reduce(0, +)
        guard sum > 0 else { return nil }
        let best = totals.max { ($0.value, firstStart[$1.key] ?? 0, $1.key) < ($1.value, firstStart[$0.key] ?? 0, $0.key) }
        return best.map { Label(speaker: $0.key, purity: $0.value / sum) }
    }

    public static func foreignWords(_ words: [TimeSpan], speaker: String, reference: [ReferenceUtterance]) -> Int {
        words.count { word in
            guard let label = label(word, reference: reference) else { return false }
            return label.speaker != speaker
        }
    }

    public static func score(
        transcript: [TimeSpan], words: [[TimeSpan]] = [], reference: [ReferenceUtterance], hypothesis: [SpeakerSegment], purity: Double = 0.8
    ) -> Result {
        let mapping = DiarizationScoring.bestMapping(reference: reference, hypothesis: hypothesis)
        var result = Result(
            correct: 0, total: 0, wrongSeconds: 0, totalSeconds: 0, dropped: 0, mixed: 0,
            byDuration: DiarizationBreakdown.durationLabels.map { DiarizationBreakdown.Tally(label: $0) },
            hypothesisSpeakers: Set(hypothesis.map(\.speaker)).count
        )
        var previous: String?
        let lines = transcript.enumerated()
            .map { (span: $0.element, words: $0.offset < words.count ? words[$0.offset] : []) }
            .sorted { $0.span.start < $1.span.start }
        for (span, lineWords) in lines {
            let assigned = SpeakerAssignment.assign(start: span.start, end: span.end, segments: hypothesis, previous: previous)
            previous = assigned
            guard let truth = label(span, reference: reference) else {
                result.dropped += 1
                continue
            }
            if truth.purity < purity { result.mixed += 1 }
            let ok = assigned.flatMap { mapping[$0] } == truth.speaker
            let mixed = foreignWords(lineWords, speaker: truth.speaker, reference: reference) >= mixedWordThreshold
            if mixed { result.mixedLines += 1 }
            if mixed || !ok { result.wrongOrMixed += 1 }
            result.total += 1
            result.totalSeconds += span.duration
            if ok { result.correct += 1 } else { result.wrongSeconds += span.duration }
            let bucket = DiarizationBreakdown.durationEdges.firstIndex { span.duration < $0 } ?? DiarizationBreakdown.durationEdges.count
            result.byDuration[bucket].add(ok)
        }
        return result
    }
}

public enum BoundaryOffset {
    public static func nearest(_ points: [Double], to targets: [Double]) -> [Double] {
        let sorted = targets.sorted()
        guard !sorted.isEmpty else { return [] }
        return points.map { p in
            var lo = 0
            var hi = sorted.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if sorted[mid] < p { lo = mid + 1 } else { hi = mid }
            }
            var best = Double.infinity
            if lo < sorted.count { best = min(best, abs(sorted[lo] - p)) }
            if lo > 0 { best = min(best, abs(sorted[lo - 1] - p)) }
            return best
        }
    }

    public static func median(_ values: [Double]) -> Double? {
        let s = values.sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
