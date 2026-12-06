import Foundation

public struct RecognizedText: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    public var words: [TimeSpan]

    public init(start: Double, end: Double, text: String, words: [TimeSpan] = []) {
        self.start = start
        self.end = end
        self.text = text
        self.words = words
    }
}

public enum WhisperText {
    public static func clean(_ text: String) -> String {
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "<|") {
            result += rest[rest.startIndex..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "|>") else {
                rest = rest[open.lowerBound...]
                break
            }
            rest = rest[close.upperBound...]
        }
        result += rest
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum FinalTranscript {
    public struct Track: Sendable, Equatable {
        public var channel: Channel
        public var texts: [RecognizedText]
        public var segments: [SpeakerSegment]

        public init(channel: Channel, texts: [RecognizedText], segments: [SpeakerSegment]) {
            self.channel = channel
            self.texts = texts
            self.segments = segments
        }
    }

    /// 話者分離の話者（`S1` など）→ 文字起こしの話者の番号（`build` と同じ振り方）
    public static func speakerNumbers(_ track: Track) -> [String: Int] {
        guard track.channel.isNumbered else { return [:] }
        var numbers: [String: Int] = [:]
        var previous: String?
        let texts = track.texts.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
        for t in texts where !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let id = SpeakerAssignment.assign(start: t.start, end: t.end, segments: track.segments, previous: previous)
            previous = id ?? previous
            if let id, numbers[id] == nil { numbers[id] = numbers.count + 1 }
        }
        return numbers
    }

    public static func build(_ tracks: [Track], makeID: () -> UUID = UUID.init) -> [Utterance] {
        var all: [(offset: Int, utterance: Utterance)] = []
        var offset = 0
        for track in tracks {
            var numbers: [String: Int] = [:]
            var previous: String?
            let texts = track.texts.enumerated()
                .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
                .map(\.element)
            for t in texts {
                let text = t.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let speaker: SpeakerLabel
                if track.channel.isNumbered {
                    let id = SpeakerAssignment.assign(start: t.start, end: t.end, segments: track.segments, previous: previous)
                    previous = id ?? previous
                    let number = id.map { key in
                        if let n = numbers[key] { return n }
                        let n = numbers.count + 1
                        numbers[key] = n
                        return n
                    }
                    speaker = SpeakerLabel(channel: track.channel, number: number)
                } else {
                    speaker = SpeakerLabel(channel: track.channel, number: nil)
                }
                all.append((offset, Utterance(id: makeID(), speaker: speaker, start: t.start, end: max(t.start, t.end), text: text)))
                offset += 1
            }
        }
        return all
            .sorted { ($0.utterance.start, $0.offset) < ($1.utterance.start, $1.offset) }
            .map(\.utterance)
    }

    public static func removingEcho(_ utterances: [Utterance]) -> [Utterance] {
        let remote = utterances.filter { $0.channel == .remote }
        guard !remote.isEmpty else { return utterances }
        return EchoFilter.filter(mic: utterances, remote: remote)
    }

    public static func place(_ texts: [RecognizedText], in chunk: TimeSpan) -> [RecognizedText] {
        func clamp(_ t: Double) -> Double { min(chunk.end, max(chunk.start, chunk.start + t)) }
        return texts.compactMap { t in
            let text = WhisperText.clean(t.text)
            guard !text.isEmpty else { return nil }
            let start = clamp(t.start)
            return RecognizedText(
                start: start, end: max(start, clamp(t.end)), text: text,
                words: t.words.map { w in
                    let s = clamp(w.start)
                    return TimeSpan(start: s, end: max(s, clamp(w.end)))
                }
            )
        }
    }
}
