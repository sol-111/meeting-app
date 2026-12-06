import Foundation

/// 自分の声を見分ける（docs/decisions/2026-12-04_meeting-voiceprints.md「実装（自分だけ）」）。
/// 声の特徴は話者分離のモデルが出す 256 次元の数の並び。音声には戻せない
public enum VoiceTuning {
    /// 自分とみなす近さ（余弦）の下限。誤って付けるより付けないほうへ寄せる（本物の会議で詰める）
    public static let threshold = 0.65
    /// いちばん近い人と 2 番目の人の差の下限
    public static let margin = 0.15
    /// これより短い区間は使わない（秒）
    public static let minSegmentSeconds = 2.0
    /// 1 区間の長さの上限（秒。長い区間はこの長さずつに切る）
    public static let maxSegmentSeconds = 8.0
    /// 話者ごとに使う区間の数の上限（長い順）
    public static let maxSegments = 24
    /// これより合計が短い話者は特徴を作らない（秒）
    public static let minTotalSeconds = 10.0
    /// 覚えた声に足すとき、これまでの分を重く見る上限（1 回の会議で覚えた声が大きく動かないように、かつ古い声に縛られすぎないように）
    public static let maxHistoryWeight = 20.0
}

public enum VoiceMath {
    public static func norm(_ v: [Float]) -> Double {
        (v.reduce(0.0) { $0 + Double($1) * Double($1) }).squareRoot()
    }

    public static func normalized(_ v: [Float]) -> [Float]? {
        let n = norm(v)
        guard n.isFinite, n > 0 else { return nil }
        return v.map { Float(Double($0) / n) }
    }

    /// 余弦の近さ（-1〜1）。長さが違う・どちらかが 0 なら nil
    public static func cosine(_ a: [Float], _ b: [Float]) -> Double? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        let na = norm(a), nb = norm(b)
        guard na > 0, nb > 0 else { return nil }
        var dot = 0.0
        for i in a.indices { dot += Double(a[i]) * Double(b[i]) }
        let value = dot / (na * nb)
        return value.isFinite ? value : nil
    }
}

/// 特徴を取る区間を選ぶ。長い区間は 8 秒ずつに切り、2 秒未満は捨て、長い順に上限まで（時刻の順で返す）
public enum VoiceSpans {
    public static func pick(_ spans: [TimeSpan]) -> [TimeSpan] {
        let pieces = spans
            .filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
            .flatMap { span -> [TimeSpan] in
                var out: [TimeSpan] = []
                var at = span.start
                while at < span.end {
                    let end = min(span.end, at + VoiceTuning.maxSegmentSeconds)
                    out.append(TimeSpan(start: at, end: end))
                    at = end
                }
                return out
            }
            .filter { $0.duration >= VoiceTuning.minSegmentSeconds }
        return pieces
            .sorted { ($0.duration, -$0.start) > ($1.duration, -$1.start) }
            .prefix(VoiceTuning.maxSegments)
            .sorted { $0.start < $1.start }
    }

    /// 話者分離の区間を話者ごとに分けて選ぶ
    public static func bySpeaker(_ segments: [SpeakerSegment]) -> [String: [TimeSpan]] {
        var spans: [String: [TimeSpan]] = [:]
        for s in segments where s.end > s.start {
            spans[s.speaker, default: []].append(TimeSpan(start: s.start, end: s.end))
        }
        return spans.mapValues(pick).filter { !$0.value.isEmpty }
    }
}

/// 1 人ぶんの声の特徴（重心）。長さで重みを付けた平均を長さ 1 にしたもの
public struct VoiceCentroid: Codable, Equatable, Sendable {
    public var vector: [Float]
    public var seconds: Double

    public init(vector: [Float], seconds: Double) {
        self.vector = vector
        self.seconds = seconds
    }

    /// 区間ごとの特徴（長さ付き）から作る。2 秒未満の区間は捨て、合計が 10 秒に満たなければ作らない
    public static func make(_ samples: [(vector: [Float], seconds: Double)]) -> VoiceCentroid? {
        let usable = samples.filter { $0.seconds >= VoiceTuning.minSegmentSeconds && !$0.vector.isEmpty && $0.seconds.isFinite }
        guard let dimension = usable.first?.vector.count else { return nil }
        let same = usable.filter { $0.vector.count == dimension }
        let total = same.reduce(0) { $0 + $1.seconds }
        guard total >= VoiceTuning.minTotalSeconds else { return nil }
        var sum = [Double](repeating: 0, count: dimension)
        for s in same {
            guard let unit = VoiceMath.normalized(s.vector) else { continue }
            for i in 0..<dimension { sum[i] += Double(unit[i]) * s.seconds }
        }
        guard let vector = VoiceMath.normalized(sum.map(Float.init)) else { return nil }
        return VoiceCentroid(vector: vector, seconds: total)
    }
}

/// 覚えた自分の声
public struct SelfVoice: Codable, Equatable, Sendable {
    public var vector: [Float]
    /// 覚えた回数（会議と「自分の声を覚える」）
    public var meetings: Int
    public var seconds: Double
    public var updatedAt: Date

    public init(vector: [Float], meetings: Int, seconds: Double, updatedAt: Date) {
        self.vector = vector
        self.meetings = meetings
        self.seconds = seconds
        self.updatedAt = updatedAt
    }

    /// 新しい重心を足す。これまでの分は回数で重み（上限あり）、新しい分は 1
    public func merging(_ centroid: VoiceCentroid, at date: Date) -> SelfVoice {
        guard centroid.vector.count == vector.count, let new = VoiceMath.normalized(centroid.vector) else {
            return SelfVoice(vector: centroid.vector, meetings: 1, seconds: centroid.seconds, updatedAt: date)
        }
        let weight = min(Double(max(1, meetings)), VoiceTuning.maxHistoryWeight)
        let mixed = zip(vector, new).map { Float((Double($0) * weight + Double($1)) / (weight + 1)) }
        return SelfVoice(
            vector: VoiceMath.normalized(mixed) ?? new, meetings: meetings + 1, seconds: seconds + centroid.seconds, updatedAt: date
        )
    }
}

/// 置き場の根の `voiceprints.json`。見分けるかどうかと、覚えた自分の声
public struct VoiceProfile: Codable, Equatable, Sendable {
    public static let version = 1
    public var enabled: Bool
    public var voice: SelfVoice?

    public init(enabled: Bool = true, voice: SelfVoice? = nil) {
        self.enabled = enabled
        self.voice = voice
    }

    enum CodingKeys: String, CodingKey { case version, enabled, voice }

    /// 読めない所は捨てる（壊れた声は覚えていないことにする）
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        let voice = try? c.decodeIfPresent(SelfVoice.self, forKey: .voice)
        self.voice = voice.flatMap { $0.vector.isEmpty || VoiceMath.normalized($0.vector) == nil ? nil : $0 }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(voice, forKey: .voice)
    }

    public mutating func learn(_ centroid: VoiceCentroid, at date: Date) {
        guard VoiceMath.normalized(centroid.vector) != nil else { return }
        voice = voice?.merging(centroid, at: date) ?? SelfVoice(vector: centroid.vector, meetings: 1, seconds: centroid.seconds, updatedAt: date)
    }
}

/// どの話者を自分とみなしたか
public struct VoiceDecision: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case matched
        case belowThreshold
        case tooClose
        case noCandidates
        case noVoice
        case disabled
        case rejected
        case alreadyNamed
    }

    public var chosen: Int?
    public var reason: Reason
    public var best: Double?
    public var second: Double?
    public var threshold: Double
    public var margin: Double

    public init(chosen: Int?, reason: Reason, best: Double? = nil, second: Double? = nil, threshold: Double = VoiceTuning.threshold, margin: Double = VoiceTuning.margin) {
        self.chosen = chosen
        self.reason = reason
        self.best = best
        self.second = second
        self.threshold = threshold
        self.margin = margin
    }
}

public enum VoiceMatch {
    /// 話者（番号 → 重心）の中から自分を 1 人だけ選ぶ。近さが下限以上、かつ 2 番目との差が余白以上のときだけ
    public static func decide(
        voice: [Float], speakers: [Int: VoiceCentroid], threshold: Double = VoiceTuning.threshold, margin: Double = VoiceTuning.margin
    ) -> (decision: VoiceDecision, scores: [Int: Double]) {
        var scores: [Int: Double] = [:]
        for (number, centroid) in speakers {
            if let s = VoiceMath.cosine(voice, centroid.vector) { scores[number] = s }
        }
        let ranked = scores.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }
        guard let best = ranked.first else {
            return (VoiceDecision(chosen: nil, reason: .noCandidates, threshold: threshold, margin: margin), scores)
        }
        let second = ranked.dropFirst().first?.value
        func decision(_ chosen: Int?, _ reason: VoiceDecision.Reason) -> VoiceDecision {
            VoiceDecision(chosen: chosen, reason: reason, best: best.value, second: second, threshold: threshold, margin: margin)
        }
        guard best.value >= threshold else { return (decision(nil, .belowThreshold), scores) }
        if let second, best.value - second < margin { return (decision(nil, .tooClose), scores) }
        return (decision(best.key, .matched), scores)
    }
}

/// 会議のフォルダの `voices.json`。話者ごとの声の特徴と、自分を選んだ結果（音声は残さない）
public struct MeetingVoices: Codable, Equatable, Sendable {
    public struct Speaker: Codable, Equatable, Sendable {
        public var channel: Channel
        public var number: Int
        public var centroid: VoiceCentroid
        /// 覚えた自分の声との近さ（調整のため残す）
        public var score: Double?

        public init(channel: Channel, number: Int, centroid: VoiceCentroid, score: Double? = nil) {
            self.channel = channel
            self.number = number
            self.centroid = centroid
            self.score = score
        }

        public var label: SpeakerLabel { SpeakerLabel(channel: channel, number: number) }
    }

    public static let version = 1
    public var speakers: [Speaker]
    public var decision: VoiceDecision?
    /// 利用者が「自分ではない」とした（作り直しても自動では付けない）
    public var rejected: Bool

    public init(speakers: [Speaker] = [], decision: VoiceDecision? = nil, rejected: Bool = false) {
        self.speakers = speakers
        self.decision = decision
        self.rejected = rejected
    }

    enum CodingKeys: String, CodingKey { case version, speakers, decision, rejected }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speakers = ((try? c.decodeIfPresent([Speaker].self, forKey: .speakers)) ?? nil) ?? []
        decision = (try? c.decodeIfPresent(VoiceDecision.self, forKey: .decision)) ?? nil
        rejected = ((try? c.decodeIfPresent(Bool.self, forKey: .rejected)) ?? nil) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(speakers, forKey: .speakers)
        try c.encodeIfPresent(decision, forKey: .decision)
        if rejected { try c.encode(rejected, forKey: .rejected) }
    }

    public func centroid(for label: SpeakerLabel) -> VoiceCentroid? {
        speakers.first { $0.label == label }?.centroid
    }
}

/// 話者の名前を付け直したとき、自分の声について何をするか
public enum VoiceSelfNaming {
    /// 自動で付ける名前
    public static let name = "自分"

    public struct Outcome: Equatable, Sendable {
        /// 自動で付けた印を残す話者
        public var automatic: SpeakerLabel?
        /// 人が自分と名付けた話者（その声を覚える）
        public var learn: [SpeakerLabel]
        /// 自動で付けた「自分」を人が外した・変えた
        public var rejected: Bool

        public init(automatic: SpeakerLabel?, learn: [SpeakerLabel], rejected: Bool) {
            self.automatic = automatic
            self.learn = learn
            self.rejected = rejected
        }
    }

    public static func isSelf(_ name: String?) -> Bool {
        name.flatMap(SpeakerNames.normalize) == Self.name
    }

    /// 声で見分ける対象（マイク 1 本に何人も入る経路）
    public static func isTarget(_ channel: Channel) -> Bool {
        channel == .inPerson || channel == .room
    }

    public static func apply(old: SpeakerNames, new: SpeakerNames, automatic: SpeakerLabel?) -> Outcome {
        var keep = automatic
        var rejected = false
        if let automatic, !isSelf(new.names[automatic]) {
            keep = nil
            rejected = true
        }
        let learn = new.names
            .filter { isTarget($0.key.channel) && isSelf($0.value) && !isSelf(old.names[$0.key]) && $0.key != automatic }
            .map(\.key)
            .sorted { ($0.channel.rawValue, $0.number ?? 0) < ($1.channel.rawValue, $1.number ?? 0) }
        return Outcome(automatic: keep, learn: learn, rejected: rejected)
    }
}

/// 声の置き場の JSON（日時は ISO 8601）
public enum VoiceJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}
