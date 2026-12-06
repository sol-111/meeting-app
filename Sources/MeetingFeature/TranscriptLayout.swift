import Foundation
import MeetingDomain
import TranscriptDomain

/// 会議の画面の文字起こしの並べ方（話者ごとの割合・続けての発言のまとまり・絞り込み・検索の前後移動）
public enum TranscriptLayout {
    /// 話者の発言の割合
    public struct SpeakerShare: Equatable, Sendable {
        public var speaker: SpeakerLabel
        /// 0〜100（話した長さの割合。長さが取れない行は字数で数える）
        public var percent: Int
        public var lines: Int

        public init(speaker: SpeakerLabel, percent: Int, lines: Int) {
            self.speaker = speaker
            self.percent = percent
            self.lines = lines
        }
    }

    /// 同じ人の続けての発言のまとまり
    public struct Group: Equatable, Sendable, Identifiable {
        public var speaker: SpeakerLabel
        public var lines: [NumberedLine]

        /// まとまりの最初の行の番号
        public var id: Int { lines.first?.number ?? 0 }

        public init(speaker: SpeakerLabel, lines: [NumberedLine]) {
            self.speaker = speaker
            self.lines = lines
        }
    }

    /// 同じ人でも、この秒数より間が空いたら別のまとまりにする
    public static let groupGap: Double = 60
    /// 1 まとまりの行の上限（長くなりすぎて道具や番号が遠くならないように）
    public static let groupLimit = 6

    /// 話者ごとの割合（多い順。同じなら先に話した順）。合計がおおよそ 100 になるよう四捨五入する
    public static func shares(_ lines: [NumberedLine]) -> [SpeakerShare] {
        var weight: [SpeakerLabel: Double] = [:]
        var count: [SpeakerLabel: Int] = [:]
        var order: [SpeakerLabel] = []
        for line in lines {
            let speaker = line.utterance.speaker
            if count[speaker] == nil { order.append(speaker) }
            count[speaker, default: 0] += 1
            weight[speaker, default: 0] += amount(line.utterance)
        }
        let total = weight.values.reduce(0, +)
        let shares = order.map { speaker in
            SpeakerShare(
                speaker: speaker,
                percent: total > 0 ? Int(((weight[speaker] ?? 0) / total * 100).rounded()) : 0,
                lines: count[speaker] ?? 0
            )
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return shares.sorted { a, b in
            let wa = weight[a.speaker] ?? 0, wb = weight[b.speaker] ?? 0
            return wa != wb ? wa > wb : (rank[a.speaker] ?? 0) < (rank[b.speaker] ?? 0)
        }
    }

    /// 話した長さ（秒）。長さが取れなければ字数を秒に見立てる（1 秒 ≒ 6 字）
    static func amount(_ utterance: Utterance) -> Double {
        let length = utterance.end - utterance.start
        if length.isFinite, length > 0 { return length }
        return Double(utterance.text.count) / 6
    }

    /// 続けての発言をまとめる（同じ話者・間が `gap` 秒以内・`limit` 行まで）
    public static func groups(_ lines: [NumberedLine], gap: Double = groupGap, limit: Int = groupLimit) -> [Group] {
        var result: [Group] = []
        for line in lines {
            if var last = result.last, last.speaker == line.utterance.speaker, last.lines.count < limit,
               let previous = last.lines.last, line.number == previous.number + 1,
               line.utterance.start - max(previous.utterance.end, previous.utterance.start) <= gap {
                last.lines.append(line)
                result[result.count - 1] = last
            } else {
                result.append(Group(speaker: line.utterance.speaker, lines: [line]))
            }
        }
        return result
    }

    /// 話者で絞る（nil なら全員）
    public static func filtered(_ lines: [NumberedLine], speaker: SpeakerLabel?) -> [NumberedLine] {
        guard let speaker else { return lines }
        return lines.filter { $0.utterance.speaker == speaker }
    }

    /// 検索に当たる行の番号（上から順）
    public static func hits(_ lines: [NumberedLine], query: String) -> [Int] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return MeetingDisplay.matching(lines, query: query).map(\.number)
    }

    /// 検索の前後移動。今の位置が無ければ、進むなら最初・戻るなら最後。端まで行ったら反対の端へ回る
    public static func step(_ current: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current, current < count else { return forward ? 0 : count - 1 }
        return forward ? (current + 1) % count : (current - 1 + count) % count
    }

    /// 「2 / 3」の字（当たりが無ければ「0件」）
    public static func position(_ current: Int?, count: Int) -> String {
        guard count > 0 else { return "0件" }
        return "\(current.map { $0 + 1 } ?? 0) / \(count)"
    }

    /// その行を含むまとまりの id（スクロール先）
    public static func groupID(of line: Int, in groups: [Group]) -> Int? {
        groups.first { group in group.lines.contains { $0.number == line } }?.id
    }

    /// まとまりの番号の字（#12 や #12–14）
    public static func numberRange(_ group: Group) -> String {
        guard let first = group.lines.first?.number, let last = group.lines.last?.number else { return "" }
        return first == last ? "#\(first)" : "#\(first)–\(last)"
    }
}
