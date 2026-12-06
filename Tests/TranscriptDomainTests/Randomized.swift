import Foundation

struct SplitMix: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct VTTCue: Equatable {
    var speaker: String
    var startMillis: Int
    var endMillis: Int
    var text: String

    static let speakers = ["", "山田 太郎", "佐藤", "Tanaka", "李"]
    static let words = ["本日は", "よろしく", "お願いします。", "はい", "見積もりを", "十二月", "Stripe", "😀", "1", "、"]

    static func random(count: Int, using random: inout SplitMix) -> [VTTCue] {
        var at = 0
        return (0..<count).map { _ in
            at += Int.random(in: 0...90_000, using: &random)
            let length = Int.random(in: 0...20_000, using: &random)
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in words.randomElement(using: &random) ?? "" }.joined()
            return VTTCue(speaker: speakers.randomElement(using: &random) ?? "", startMillis: at, endMillis: at + length, text: text)
        }
    }

    static func clock(_ millis: Int, separator: String = ".") -> String {
        String(format: "%02d:%02d:%02d%@%03d", millis / 3_600_000, millis / 60000 % 60, millis / 1000 % 60, separator, millis % 1000)
    }

    static func webVTT(_ cues: [VTTCue], newline: String = "\n") -> String {
        let blocks = cues.enumerated().map { index, cue in
            let body = cue.speaker.isEmpty ? cue.text : "<v \(cue.speaker)>\(cue.text)</v>"
            return ["id-\(index)", "\(clock(cue.startMillis)) --> \(clock(cue.endMillis)) align:start", body].joined(separator: newline)
        }
        return (["WEBVTT"] + blocks).joined(separator: newline + newline) + newline
    }
}
