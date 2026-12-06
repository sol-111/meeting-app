import ClaudeCLIDomain
@testable import ClaudeCLIKit
import Foundation
import Testing

/// 種を固定した乱数（SplitMix64）。HQDomainTests の `Randomized.swift` と同じ並び（テストの target をまたいで共有できないので写す）
private struct SeededRandom: RandomNumberGenerator {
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

/// 回し方は HQDomainTests の `Randomized` と同じ（`HQ_RANDOM_SEED`・`HQ_RANDOM_ROUNDS`、既定は 200 回）
private enum Rounds {
    static func forEach(seed value: UInt64, _ body: (_ seed: UInt64, _ random: inout SeededRandom) throws -> Void) rethrows {
        let base = number("HQ_RANDOM_SEED") ?? value
        let rounds = Int(clamping: number("HQ_RANDOM_ROUNDS").map { max($0, 1) } ?? 200)
        for round in 0 ..< UInt64(rounds) {
            var random = SeededRandom(seed: base &+ round)
            try body(base &+ round, &random)
        }
    }

    /// 環境変数の数（10 進か 0x の 16 進）。読めなければ既定で通したように見せず、テストを落とす
    static func number(_ name: String) -> UInt64? {
        guard let text = ProcessInfo.processInfo.environment[name]?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let value = text.lowercased().hasPrefix("0x") ? UInt64(text.dropFirst(2), radix: 16) : UInt64(text)
        if value == nil { Issue.record("\(name)=\(text) を数として読めません") }
        return value
    }

    static let alphabet: [Character] = Array("abcXYZ019 -_/.:#@*~`\"'\\{}[],\r\t　日本語の証拠😀") + ["e\u{301}", "\u{2028}"]

    static func string(_ random: inout SeededRandom, length: ClosedRange<Int> = 0 ... 24, from chars: [Character] = alphabet) -> String {
        String((0 ..< Int.random(in: length, using: &random)).compactMap { _ in chars.randomElement(using: &random) })
    }
}

/// claude の NDJSON を読む処理（行に分ける `NDJSONSplitter` と、1 行を読む `EventDecoder`）を、種を固定した乱択入力で確かめる（案 8）。
/// 実物の形は `EventDecoderTests`（Fixtures）で固定してあり、ここでは性質（切れ目に依らない・落ちない・余計に読まない・書いた文字が戻る）を見る
@Suite struct RandomizedStreamTests {
    /// 文を、バイトの任意の位置（多バイト文字の途中も）で切る
    private func chunks(_ data: Data, _ random: inout SeededRandom) -> [Data] {
        var result: [Data] = []
        var start = data.startIndex
        while start < data.endIndex {
            let end = min(data.endIndex, start + Int.random(in: 1 ... 40, using: &random))
            result.append(data[start ..< end])
            start = end
        }
        return result
    }

    private func split(_ data: Data, _ random: inout SeededRandom) -> (lines: [Data], rest: Data?) {
        var splitter = NDJSONSplitter()
        let lines = chunks(data, &random).flatMap { splitter.append($0) }
        return (lines, splitter.flush())
    }

    @Test func 行の分け方はチャンクの切れ目に依らず空行を落とし行末のCRを1つ落とす() {
        Rounds.forEach(seed: 1 << 40) { seed, random in
            var text = ""
            var expected: [String] = []
            for _ in 0 ..< Int.random(in: 0 ... 8, using: &random) {
                // 行の中の CR（行末の CR を 2 つ重ねたものも）と、空行・CR だけの行を混ぜる
                let line = Int.random(in: 0 ... 5, using: &random) == 0 ? ["", "\r"].randomElement(using: &random) ?? "" : Rounds.string(&random)
                let crlf = Bool.random(using: &random)
                text += line + (crlf ? "\r\n" : "\n")
                let kept = crlf ? line : (line.utf8.last == UInt8(ascii: "\r") ? String(decoding: Array(line.utf8.dropLast()), as: UTF8.self) : line)
                if !kept.isEmpty { expected.append(kept) }
            }
            let tail = Bool.random(using: &random) ? Rounds.string(&random, length: 1 ... 12) : ""
            text += tail

            let data = Data(text.utf8)
            let chunked = split(data, &random)
            #expect(chunked.lines.map { String(decoding: $0, as: UTF8.self) } == expected, "種 \(seed)")
            // 改行の無い末尾も、行と同じく CR を 1 つ落とし、空なら無し
            let tailKept = tail.utf8.last == UInt8(ascii: "\r") ? String(decoding: Array(tail.utf8.dropLast()), as: UTF8.self) : tail
            #expect(chunked.rest.map { String(decoding: $0, as: UTF8.self) } == (tailKept.isEmpty ? nil : tailKept), "種 \(seed)")
            // 1 つのチャンクで渡しても同じ
            var whole = NDJSONSplitter()
            #expect(whole.append(data) == chunked.lines && whole.flush() == chunked.rest, "種 \(seed)")
        }
    }

    // MARK: - 1 行を読む

    /// 形の違う値（大きな数・負の数・小数・真偽・null・空の配列とオブジェクト・文字列）
    private func anyValue(_ random: inout SeededRandom, depth: Int = 0) -> Any {
        switch Int.random(in: 0 ... (depth > 1 ? 7 : 9), using: &random) {
        case 0: return Rounds.string(&random)
        case 1: return [Int.max, Int.min, -1, 0, 1, 2_000].randomElement(using: &random) ?? 0
        case 2: return [0.5, -3.25, 1e300].randomElement(using: &random) ?? 0.5
        case 3: return Bool.random(using: &random)
        case 4: return NSNull()
        case 5: return [Any]()
        case 6: return [String: Any]()
        case 7: return Self.numberMarker
        case 8: return (0 ..< Int.random(in: 1 ... 3, using: &random)).map { _ in anyValue(&random, depth: depth + 1) }
        default: return ["type": "text", "text": anyValue(&random, depth: depth + 1)]
        }
    }

    /// JSON に書いたあとで、JSONSerialization では作れない数のリテラル（-1e400 は -inf として読める）に差し替える印
    private static let numberMarker = "\u{1}NUM\u{1}"
    private static let rawNumbers = ["-1e400", "1e400", "123456789012345678901234567890", "-0.0", "1E-400", "1e19", "2.0", "-9223372036854775809"]

    private func injectNumbers(_ data: Data, _ random: inout SeededRandom) -> Data {
        let parts = String(decoding: data, as: UTF8.self).components(separatedBy: #""\u0001NUM\u0001""#)
        var text = parts.first ?? ""
        for part in parts.dropFirst() {
            text += (Self.rawNumbers.randomElement(using: &random) ?? "0") + part
        }
        return Data(text.utf8)
    }

    /// 実物の行を、キーを消す・形の違う値に替える・知らないキーを足すことで崩す
    private func mutate(_ value: Any, _ random: inout SeededRandom) -> Any {
        if var object = value as? [String: Any] {
            for key in object.keys.sorted() {
                switch Int.random(in: 0 ... 11, using: &random) {
                case 0: object[key] = nil
                case 1: object[key] = anyValue(&random)
                default: object[key] = mutate(object[key] ?? NSNull(), &random)
                }
            }
            if Int.random(in: 0 ... 5, using: &random) == 0 { object["x-extra"] = anyValue(&random) }
            return object
        }
        if let array = value as? [Any] {
            return array.map { mutate($0, &random) }
        }
        return value
    }

    private func fixture() throws -> [[String: Any]] {
        let url = try #require(Bundle.module.url(forResource: "turn-with-approval", withExtension: "ndjson", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    /// 実物の 1 ターンに無い種類の行（形は EventDecoder の読み方と EventDecoderTests の例に合わせた）
    private static var otherShapes: [[String: Any]] { [
        ["type": "control_request", "request_id": "q1", "request": ["subtype": "can_use_tool", "tool_name": "AskUserQuestion", "input": ["questions": [
            ["question": "どちら？", "header": "選ぶ", "multiSelect": false, "options": [["label": "A", "description": "a"], ["label": "A"], ["label": "B"]]],
            ["question": "どちら？", "options": [["label": ""]]],
        ]], "permission_suggestions": [["type": "addRules", "behavior": "allow", "rules": [["toolName": "Bash", "ruleContent": "ls"]]]]]],
        ["type": "rate_limit_event", "rate_limit_info": ["status": "allowed", "unifiedWindows": ["five_hour": ["utilization": 0.5, "resetsAt": 1_800_000_000], "seven_day": ["utilization": 0.2]]]],
        ["type": "control_response", "response": ["subtype": "success", "response": ["commands": [["name": "compact", "description": "d", "builtin": true], ["name": ""]]]]],
        ["type": "control_response", "response": ["subtype": "success", "response": ["mcpServers": [["name": "x", "status": "connected", "tools": [1, 2]], ["status": "failed"]]]]],
        ["type": "control_response", "response": ["subtype": "error", "error": "no"]],
        ["type": "system", "subtype": "compact_boundary", "compact_metadata": ["pre_tokens": 100, "post_tokens": 10]],
        ["type": "system", "subtype": "background_tasks_changed", "tasks": [["task_type": "shell", "description": "npm run dev"]], "parent_tool_use_id": NSNull()],
        ["type": "system", "subtype": "status", "permissionMode": "plan"],
        ["type": "assistant", "message": ["content": [["type": "text", "text": "x"]], "usage": ["input_tokens": 3, "cache_read_input_tokens": 4, "cache_creation_input_tokens": 5]]],
        ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t", "content": [["type": "text", "text": "a"], ["type": "image"]], "is_error": true]]]],
        ["type": "result", "subtype": "error_max_budget_usd", "session_id": "s", "is_error": true, "result": "r", "total_cost_usd": 0.1, "duration_ms": 5, "num_turns": 0],
    ] }

    private func encode(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// 1 行を読んだ結果が守るべき性質
    private func checkInvariants(_ object: [String: Any], _ decoded: EventDecoder.Decoded, seed: UInt64) {
        let events = decoded.events
        let type = object["type"] as? String
        let parent = object["parent_tool_use_id"]
        // サブエージェントの行（parent_tool_use_id が null でない）は、本体の吹き出しに混ぜない
        if ["stream_event", "assistant", "user"].contains(type), parent != nil, !(parent is NSNull) {
            #expect(events.isEmpty, "種 \(seed)")
        }
        // 承認の元の入力は、承認要求 1 件と組で、同じ ID のときだけ持ち越す
        if let pending = decoded.pendingApprovalInput {
            #expect(type == "control_request", "種 \(seed)")
            if case let .approvalRequested(request)? = events.first {
                #expect(events.count == 1 && request.id == pending.requestID, "種 \(seed)")
                // 入力がオブジェクトでないか、書き戻せない数（-inf）を含むときは持ち越さない（許可は断り、拒否だけ返せる）
                let input = (object["request"] as? [String: Any])?["input"] as? [String: Any]
                #expect((pending.input == nil) == (input.map(JSONSerialization.isValidJSONObject) != true), "種 \(seed)")
            } else {
                Issue.record("種 \(seed): 承認の入力だけを持ち越した \(events)")
            }
        }
        for event in events {
            switch event {
            case let .toolResult(result):
                #expect(result.text.count <= EventDecoder.toolResultLimit, "種 \(seed)")
            case let .assistantText(text):
                #expect(text.isEmpty == false, "種 \(seed)")
            case let .contextUsage(tokens):
                #expect(tokens > 0, "種 \(seed)")
            case let .approvalRequested(request):
                // 質問は文が重ならず、選択肢の名前は空でなく重ならない（答えを文と名前で覚えるため）
                if let questions = request.questions {
                    #expect(Set(questions.map(\.question)).count == questions.count && questions.allSatisfy { !$0.question.isEmpty }, "種 \(seed)")
                    #expect(questions.allSatisfy { q in Set(q.options.map(\.label)).count == q.options.count && q.options.allSatisfy { !$0.label.isEmpty } }, "種 \(seed)")
                }
                #expect(request.suggestedRule.map { !$0.toolName.isEmpty } ?? true, "種 \(seed)")
            case let .planUsage(usage):
                #expect(usage.fiveHour != nil || usage.sevenDay != nil, "種 \(seed)")
                for window in [usage.fiveHour, usage.sevenDay].compactMap({ $0 }) {
                    #expect((0 ... 1).contains(window.utilization) && (window.resetsAt?.timeIntervalSince1970.isFinite ?? true), "種 \(seed)")
                }
            case let .turnFinished(result):
                #expect(result.costUSD?.isFinite ?? true, "種 \(seed)")
            case let .commandsListed(commands):
                #expect(commands.allSatisfy { !$0.name.isEmpty }, "種 \(seed)")
            case .undecodable:
                Issue.record("種 \(seed): JSON のオブジェクトなのに読めない行にした")
            default:
                break
            }
        }
        // 知らない type は何も出さない
        let known = ["system", "stream_event", "assistant", "user", "control_request", "control_response", "result", "rate_limit_event"]
        if let type, !known.contains(type) { #expect(events.isEmpty, "種 \(seed)") }
    }

    @Test func 崩した実物の行を読んでも落ちず余計なものを出さない() throws {
        let fixture = try fixture()
        #expect(fixture.count == 8)
        let lines = fixture + Self.otherShapes
        // 崩していない行も、性質を満たす
        for line in lines { checkInvariants(line, EventDecoder.decode(try encode(line)), seed: 0) }
        try Rounds.forEach(seed: 2 << 40) { seed, random in
            for line in lines {
                guard let mutated = mutate(line, &random) as? [String: Any] else { continue }
                let data = injectNumbers(try encode(mutated), &random)
                let decoded = EventDecoder.decode(data)
                // 差し替えた数で読めなくなった行（1e400 など）は、読めない行 1 件になる
                if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], object["type"] is String {
                    checkInvariants(object, decoded, seed: seed)
                } else {
                    guard case .undecodable? = decoded.events.first, decoded.events.count == 1, decoded.pendingApprovalInput == nil else {
                        Issue.record("種 \(seed): \(decoded.events)")
                        continue
                    }
                }
            }
        }
    }

    @Test func JSONのオブジェクトでない行は読めない行1件になり元の文は500バイトまで() {
        Rounds.forEach(seed: 3 << 40) { seed, random in
            let samples: [String] = [
                Rounds.string(&random, length: 0 ... 900),
                #"{"type":"assistant","message":"# + Rounds.string(&random),
                "[" + Rounds.string(&random) + "]",
                #"{"type": 1}"#,
                "null",
            ]
            for sample in samples {
                let data = Data(sample.utf8)
                let isObjectWithType = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["type"] is String
                guard !isObjectWithType else { continue }
                let decoded = EventDecoder.decode(data)
                guard case let .undecodable(text)? = decoded.events.first, decoded.events.count == 1 else {
                    Issue.record("種 \(seed): \(decoded.events)")
                    continue
                }
                // 元の文は 500 バイトまで。短ければそのまま、長ければ先頭（切れた多バイト文字は置換文字になる）
                if data.count <= 500 {
                    #expect(text == sample, "種 \(seed)")
                } else {
                    // 500 バイトで切って、切れた多バイト文字（3 バイトまで）を除いた先頭のバイト列で始まる
                    let cut = data.prefix(500)
                    let head = (0 ... 3).lazy.compactMap { String(bytes: cut.dropLast($0), encoding: .utf8) }.first ?? ""
                    #expect(Data(text.utf8).starts(with: Data(head.utf8)) && text.utf8.count <= 500 + 6, "種 \(seed)")
                }
                #expect(decoded.pendingApprovalInput == nil, "種 \(seed)")
            }
        }
    }

    /// 文の差分・本文・ツールの呼び出し・ツールの結果・ターンの終わりを作り、書いた文字がそのまま戻るか
    @Test func 作った行を分けて読むと書いた文字と順がそのまま戻る() throws {
        try Rounds.forEach(seed: 4 << 40) { seed, random in
            var lines: [Data] = []
            var expected: [EngineEvent] = []
            for _ in 0 ..< Int.random(in: 1 ... 6, using: &random) {
                let text = Rounds.string(&random, length: 0 ... 40)
                let parent: Any? = [nil, NSNull(), "toolu_sub"].randomElement(using: &random) ?? nil
                let topLevel = !(parent is String)
                var object: [String: Any]
                switch Int.random(in: 0 ... 4, using: &random) {
                case 0:
                    object = ["type": "stream_event", "event": ["type": "content_block_delta", "delta": ["type": "text_delta", "text": text]]]
                    if topLevel { expected.append(.textDelta(text)) }
                case 1:
                    let command = Rounds.string(&random, length: 0 ... 10)
                    var input: [String: Any] = ["x": 1]
                    if Bool.random(using: &random) { input["command"] = command }
                    object = ["type": "assistant", "message": ["content": [["type": "text", "text": text], ["type": "tool_use", "id": "t1", "name": "Bash", "input": input]]]]
                    if topLevel {
                        if !text.isEmpty { expected.append(.assistantText(text)) }
                        // 要約はコマンド。空なら入力を詰めた JSON
                        let summary = input["command"] != nil && !command.isEmpty ? command : String(decoding: try encode(input), as: UTF8.self)
                        expected.append(.toolUse(ToolUse(id: "t1", name: "Bash", summary: summary)))
                    }
                case 2:
                    let long = String(repeating: text.isEmpty ? "a" : text, count: Int.random(in: 1 ... 120, using: &random))
                    object = ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t1", "content": long, "is_error": true]]]]
                    if topLevel { expected.append(.toolResult(ToolResult(toolUseID: "t1", isError: true, text: String(long.prefix(EventDecoder.toolResultLimit))))) }
                case 3:
                    // 足すと桁あふれする数も混ぜる（足し切れなければ Int の上限にとどめる）
                    let huge = Int.random(in: 0 ... 9, using: &random) == 0
                    let tokens = huge ? [Int.max, Int.random(in: 1 ... 5, using: &random)] : [Int.random(in: 0 ... 5_000, using: &random), Int.random(in: 0 ... 5_000, using: &random)]
                    object = ["type": "assistant", "message": ["content": [[String: Any]](), "usage": ["input_tokens": tokens[0], "cache_read_input_tokens": tokens[1]]]]
                    let total = tokens[0].addingReportingOverflow(tokens[1])
                    if topLevel, total.overflow || total.partialValue > 0 { expected.append(.contextUsage(total.overflow ? Int.max : total.partialValue)) }
                default:
                    object = ["type": "result", "session_id": "s", "result": text, "is_error": false, "num_turns": 1]
                    expected.append(.turnFinished(TurnResult(sessionID: SessionID("s"), isError: false, text: text, costUSD: nil, durationMS: nil, numTurns: 1)))
                }
                if let parent { object["parent_tool_use_id"] = parent }
                lines.append(try encode(object))
                // 知らない type の行と空行を挟む
                if Bool.random(using: &random) { lines.append(Data(#"{"type":"hook_event","x":1}"#.utf8)) }
                if Bool.random(using: &random) { lines.append(Data()) }
            }
            let stream = lines.map { $0 + Data((Bool.random(using: &random) ? "\n" : "\r\n").utf8) }.reduce(Data(), +)
            let split = split(stream, &random)
            #expect(split.rest == nil, "種 \(seed)")
            let events = split.lines.flatMap { EventDecoder.decode($0).events }
            #expect(events == expected, "種 \(seed) \(events.count) \(expected.count) \(zip(events, expected).first { $0.0 != $0.1 }.map { "\($0.0) ≠ \($0.1)" } ?? "")")
        }
    }
}
