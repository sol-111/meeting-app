import ClaudeCLIDomain
import Foundation

/// NDJSON の 1 行を EngineEvent に変える。
///
/// 形はスパイクで取った実物（Tests/ClaudeEngineTests/Fixtures）に合わせている。
/// 知らない `type` は無視し（CLI は hook・rate_limit などを多数流す）、JSON として読めない行だけ `.undecodable` にする。
public enum EventDecoder {
    public struct Decoded: Sendable {
        public var events: [EngineEvent]
        /// 承認要求の元の入力。`control_response` の `updatedInput` にそのまま返す
        /// input が nil = 元の入力をオブジェクトとして読めなかった（許可は断り、拒否だけ返せる）
        public var pendingApprovalInput: (requestID: String, input: Data?)?
    }

    static let toolResultLimit = 2_000

    public static func decode(_ line: Data) -> Decoded {
        guard
            let raw = try? JSONSerialization.jsonObject(with: line),
            let object = raw as? [String: Any],
            let type = object["type"] as? String
        else {
            return Decoded(events: [.undecodable(String(decoding: line.prefix(500), as: UTF8.self))], pendingApprovalInput: nil)
        }

        switch type {
        case "system":
            return Decoded(events: decodeSystem(object), pendingApprovalInput: nil)
        case "stream_event":
            return Decoded(events: decodeStreamEvent(object), pendingApprovalInput: nil)
        case "assistant":
            return Decoded(events: decodeAssistant(object), pendingApprovalInput: nil)
        case "user":
            return Decoded(events: decodeToolResults(object), pendingApprovalInput: nil)
        case "control_request":
            return decodeControlRequest(object)
        case "control_response":
            return Decoded(events: decodeControlResponse(object), pendingApprovalInput: nil)
        case "result":
            return Decoded(events: decodeResult(object), pendingApprovalInput: nil)
        case "rate_limit_event":
            return Decoded(events: decodeRateLimit(object), pendingApprovalInput: nil)
        default:
            return Decoded(events: [], pendingApprovalInput: nil)
        }
    }

    private static func decodeSystem(_ o: [String: Any]) -> [EngineEvent] {
        switch o["subtype"] as? String {
        case "init":
            guard let session = o["session_id"] as? String else { return [] }
            return [.initialized(EngineInfo(
                sessionID: SessionID(session),
                model: o["model"] as? String ?? "",
                permissionMode: o["permissionMode"] as? String ?? "",
                workingDirectory: o["cwd"] as? String ?? "",
                cliVersion: o["claude_code_version"] as? String
            ))]
        case "status":
            guard let mode = o["permissionMode"] as? String else { return [] }
            return [.permissionModeChanged(mode)]
        case "commands_changed":
            guard let commands = o["commands"] as? [[String: Any]] else { return [] }
            return [.commandsListed(decodeCommands(commands))]
        case "background_tasks_changed":
            // サブエージェントの中の一覧で、本体の一覧を上書きしない
            guard isTopLevel(o), let tasks = o["tasks"] as? [[String: Any]] else { return [] }
            return [.backgroundTasks(tasks.map {
                BackgroundJob(taskType: $0["task_type"] as? String ?? "", description: $0["description"] as? String ?? "")
            })]
        case "compact_boundary":
            let metadata = o["compact_metadata"] as? [String: Any]
            return [.compacted(preTokens: metadata?["pre_tokens"] as? Int, postTokens: metadata?["post_tokens"] as? Int)]
        case "permission_denied":
            return [.permissionDenied(PermissionDenial(
                toolName: o["tool_name"] as? String ?? "",
                message: o["message"] as? String ?? ""
            ))]
        default:
            return []
        }
    }

    /// サブエージェントの差分（parent_tool_use_id あり）は本体の吹き出しに混ぜない。
    private static func decodeStreamEvent(_ o: [String: Any]) -> [EngineEvent] {
        guard isTopLevel(o),
              let event = o["event"] as? [String: Any],
              event["type"] as? String == "content_block_delta",
              let delta = event["delta"] as? [String: Any],
              delta["type"] as? String == "text_delta",
              let text = delta["text"] as? String
        else { return [] }
        return [.textDelta(text)]
    }

    private static func decodeAssistant(_ o: [String: Any]) -> [EngineEvent] {
        guard isTopLevel(o),
              let message = o["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return [] }
        let blocks: [EngineEvent] = content.compactMap { block in
            switch block["type"] as? String {
            case "text":
                guard let text = block["text"] as? String, !text.isEmpty else { return nil }
                return .assistantText(text)
            case "tool_use":
                let name = block["name"] as? String ?? ""
                return .toolUse(ToolUse(
                    id: block["id"] as? String ?? "",
                    name: name,
                    summary: summarize(tool: name, input: block["input"] as? [String: Any] ?? [:])
                ))
            default:
                return nil
            }
        }
        guard let tokens = contextTokens(message["usage"]) else { return blocks }
        return blocks + [.contextUsage(tokens)]
    }

    /// 呼び出しが読んだ文脈 = 新しく読んだ分 + cache から読んだ分 + cache に書いた分
    static func contextTokens(_ usage: Any?) -> Int? {
        guard let usage = usage as? [String: Any] else { return nil }
        let keys = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
        let values = keys.compactMap { usage[$0] as? Int }
        guard !values.isEmpty else { return nil }
        // 外から来る数なので、足して桁あふれしても落ちず Int の上限にとどめる（乱択入力のテストで見つけた）
        let total = values.reduce(0) { sum, value in
            let added = sum.addingReportingOverflow(value)
            return added.overflow ? (value > 0 ? Int.max : Int.min) : added.partialValue
        }
        return total > 0 ? total : nil
    }

    private static func decodeToolResults(_ o: [String: Any]) -> [EngineEvent] {
        guard isTopLevel(o),
              let message = o["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return [] }
        return content.compactMap { block in
            guard block["type"] as? String == "tool_result" else { return nil }
            return .toolResult(ToolResult(
                toolUseID: block["tool_use_id"] as? String ?? "",
                isError: block["is_error"] as? Bool ?? false,
                text: String(flattenText(block["content"]).prefix(toolResultLimit))
            ))
        }
    }

    private static func decodeControlRequest(_ o: [String: Any]) -> Decoded {
        guard let requestID = o["request_id"] as? String,
              let request = o["request"] as? [String: Any],
              request["subtype"] as? String == "can_use_tool"
        else { return Decoded(events: [], pendingApprovalInput: nil) }

        let object = request["input"] as? [String: Any]
        let input = object ?? [:]
        // 元の入力がオブジェクトで読めないときは取っておかない（許可すると approvalResponse が投げ、画面に理由が出る）
        let inputData = object.flatMap { jsonData($0, options: [.sortedKeys]) }
        let preview = jsonData(input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let toolName = request["tool_name"] as? String ?? ""
        let approval = ApprovalRequest(
            id: requestID,
            toolName: toolName,
            toolUseID: request["tool_use_id"] as? String,
            summary: request["description"] as? String ?? summarize(tool: toolName, input: input),
            inputPreview: preview,
            blockedPath: request["blocked_path"] as? String,
            suggestedRule: suggestedRule(request["permission_suggestions"]),
            questions: UserQuestions.parse(toolName: toolName, input: input)
        )
        return Decoded(events: [.approvalRequested(approval)], pendingApprovalInput: (requestID, inputData))
    }

    /// 中身で見分ける（initialize は commands、mcp_status は mcpServers を持つ）。request_id は追わない
    private static func decodeControlResponse(_ o: [String: Any]) -> [EngineEvent] {
        guard let response = o["response"] as? [String: Any] else { return [] }
        if response["subtype"] as? String == "error" {
            return [.controlFailed(response["error"] as? String ?? "claude が要求を断りました")]
        }
        guard response["subtype"] as? String == "success",
              let body = response["response"] as? [String: Any]
        else { return [] }
        if let model = body["model"] as? String { return [.modelChanged(model)] }
        if let mode = body["mode"] as? String { return [.permissionModeChanged(mode)] }
        if let commands = body["commands"] as? [[String: Any]] {
            return [.commandsListed(decodeCommands(commands))]
        }
        if let servers = body["mcpServers"] as? [[String: Any]] {
            return [.mcpStatus(servers.compactMap { s in
                guard let name = s["name"] as? String else { return nil }
                return MCPServerStatus(
                    name: name,
                    state: .init(raw: s["status"] as? String ?? ""),
                    error: (s["error"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    toolCount: (s["tools"] as? [Any])?.count ?? 0
                )
            })]
        }
        return []
    }

    private static func decodeCommands(_ commands: [[String: Any]]) -> [SlashCommand] {
        commands.compactMap { c in
            guard let name = c["name"] as? String, !name.isEmpty else { return nil }
            return SlashCommand(
                name: name,
                description: c["description"] as? String ?? "",
                argumentHint: c["argumentHint"] as? String ?? "",
                isBuiltin: c["builtin"] as? Bool ?? false
            )
        }
    }

    /// 候補のうち、allow の規則を足す最初のもの。ファイルへの書き先（destination）は使わない（設定に残すかどうかは呼び出し側が決める）
    static func suggestedRule(_ suggestions: Any?) -> PermissionRule? {
        guard let suggestions = suggestions as? [[String: Any]] else { return nil }
        for suggestion in suggestions where suggestion["type"] as? String == "addRules" && suggestion["behavior"] as? String == "allow" {
            guard let rules = suggestion["rules"] as? [[String: Any]],
                  let first = rules.first,
                  let toolName = first["toolName"] as? String, !toolName.isEmpty
            else { continue }
            let content = (first["ruleContent"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            // ツールを丸ごと許す候補は、丸ごと許してよいツールのときだけ使う
            // 絞り込み（丸ごと許してよいツールか）はホストの方針なので、ここでは CLI の候補をそのまま返す
            return PermissionRule(toolName: toolName, ruleContent: content)
        }
        return nil
    }

    private static func decodeResult(_ o: [String: Any]) -> [EngineEvent] {
        guard let session = o["session_id"] as? String else { return [] }
        return [.turnFinished(TurnResult(
            sessionID: SessionID(session),
            isError: o["is_error"] as? Bool ?? false,
            text: o["result"] as? String ?? "",
            costUSD: finite(o["total_cost_usd"]),
            durationMS: o["duration_ms"] as? Int,
            subtype: o["subtype"] as? String,
            numTurns: o["num_turns"] as? Int
        ))]
    }

    /// `unifiedWindows` の 5 時間枠と週の枠。utilization は 0〜1、resetsAt は UNIX 秒
    private static func decodeRateLimit(_ o: [String: Any]) -> [EngineEvent] {
        guard let info = o["rate_limit_info"] as? [String: Any],
              let windows = info["unifiedWindows"] as? [String: Any]
        else { return [] }
        func window(_ key: String) -> PlanUsage.Window? {
            guard let w = windows[key] as? [String: Any], let utilization = finite(w["utilization"]) else { return nil }
            let resetsAt = finite(w["resetsAt"]).map { Date(timeIntervalSince1970: $0) }
            return PlanUsage.Window(utilization: utilization, resetsAt: resetsAt)
        }
        let usage = PlanUsage(fiveHour: window("five_hour"), sevenDay: window("seven_day"), status: info["status"] as? String)
        guard usage.fiveHour != nil || usage.sevenDay != nil else { return [] }
        return [.planUsage(usage)]
    }

    private static func isTopLevel(_ o: [String: Any]) -> Bool {
        o["parent_tool_use_id"] == nil || o["parent_tool_use_id"] is NSNull
    }

    /// ツール入力の一行要約。よく使うツールは中身の要点、それ以外は JSON を詰めて出す
    static func summarize(tool: String, input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "pattern", "url", "query", "description"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        let data = jsonData(input, options: [.sortedKeys]) ?? Data()
        return String(String(decoding: data, as: UTF8.self).prefix(200))
    }

    /// 読んだ値を JSON に書き戻す。`-1e400` は読むと -inf になり、そのまま書くと ObjC の例外で落ちる（`try?` では止まらない）ので、先に確かめる（乱択入力のテストのレビューで見つけた）
    static func jsonData(_ object: Any, options: JSONSerialization.WritingOptions) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: options)
    }

    /// 有限の数だけ（-1e400 は -inf として読める）
    private static func finite(_ value: Any?) -> Double? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else { return nil }
        return number
    }

    private static func flattenText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }
}
