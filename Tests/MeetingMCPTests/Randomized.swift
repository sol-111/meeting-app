import Foundation
import Testing

/// 種を固定した乱数（SplitMix64）。同じ種なら同じ並びになるので、落ちた入力を種から作り直せる
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 乱択入力のテストの回し方（docs/decisions/2026-11-19_pstack-adoption.md の案 8）。
/// 1 回ごとに `種 + 回の番号` を種にする。落ちた回の種は失敗の文に出るので、
/// `HQ_RANDOM_SEED=<その種> HQ_RANDOM_ROUNDS=1 swift test --filter <テスト名>` で同じ入力を作り直せる。
/// 標準の `random(in:using:)` の中身は Swift の版で変わりうるので、作り直せるのは同じ toolchain の中だけ。
/// テストごとの既定の種は `n << 40` にして、回の番号と重ならないようにする
enum Randomized {
    static var rounds: Int {
        Int(clamping: number("HQ_RANDOM_ROUNDS").map { max($0, 1) } ?? 200)
    }

    static func seed(default value: UInt64) -> UInt64 {
        number("HQ_RANDOM_SEED") ?? value
    }

    /// 環境変数の数（10 進か 0x の 16 進）。読めなければ既定で通したように見せず、テストを落とす
    static func number(_ name: String) -> UInt64? {
        guard let text = ProcessInfo.processInfo.environment[name]?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let value = text.lowercased().hasPrefix("0x") ? UInt64(text.dropFirst(2), radix: 16) : UInt64(text)
        if value == nil { Issue.record("\(name)=\(text) を数として読めません") }
        return value
    }

    /// 回ごとの種と乱数を渡して回す
    static func forEach(seed value: UInt64, _ body: (_ seed: UInt64, _ random: inout SeededRandom) throws -> Void) rethrows {
        let base = seed(default: value)
        for round in 0 ..< UInt64(rounds) {
            var random = SeededRandom(seed: base &+ round)
            try body(base &+ round, &random)
        }
    }

    /// 壊れやすい文字を多めに混ぜた文字の候補（バッククォート・引用符・改行・CR・タブ・全角・絵文字・結合文字）
    static let alphabet: [Character] = Array("abcXYZ019 -_/.:#@*~`\"'\\{}[],\n\r\t　日本語の証拠コミット😀") + ["e\u{301}", "\u{2028}"]

    static func string<R: RandomNumberGenerator>(_ random: inout R, length: ClosedRange<Int> = 0 ... 24, from chars: [Character] = alphabet) -> String {
        String((0 ..< Int.random(in: length, using: &random)).compactMap { _ in chars.randomElement(using: &random) })
    }
}
