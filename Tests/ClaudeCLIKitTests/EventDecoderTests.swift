import ClaudeCLIDomain
@testable import ClaudeCLIKit
import Foundation
import Testing

/// スパイクで取った実物の NDJSON（Fixtures/turn-with-approval.ndjson）を読ませて、形の読み違いを固定する。
@Suite struct EventDecoderTests {
    func fixtureLines() throws -> [Data] {
        let url = try #require(Bundle.module.url(forResource: "turn-with-approval", withExtension: "ndjson", subdirectory: "Fixtures"))
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n").map { Data($0.utf8) }
    }

    @Test func 実物の1ターンを順に読める() throws {
        let decoded = try fixtureLines().map(EventDecoder.decode)
        let events = decoded.flatMap(\.events)

        guard case let .initialized(info) = events[0] else { Issue.record("init が先頭にない: \(events[0])"); return }
        #expect(info.sessionID == SessionID("56b6e41e-2f9e-413a-853c-b7f3dd68ee44"))
        #expect(info.permissionMode == "default")
        #expect(info.cliVersion == "2.1.312")

        #expect(events[1] == .textDelta("done"))
        #expect(events[2] == .toolUse(ToolUse(id: "toolu_01N33SeuUwRaWn1bMThgcS4g", name: "Bash", summary: "touch probe.txt")))

        guard case let .approvalRequested(request) = events[3] else { Issue.record("承認要求が読めない: \(events[3])"); return }
        #expect(request.id == "a613bd70-5004-4055-bb48-b80aeb3b418a")
        #expect(request.toolName == "Bash")
        #expect(request.summary == "Create empty probe.txt in working directory")
        #expect(request.blockedPath == "/tmp/hq-fixture/probe.txt")
        #expect(request.inputPreview.contains("\"command\" : \"touch probe.txt\""))
        // localSettings への書き先は使わず、規則だけを取る
        #expect(request.suggestedRule == PermissionRule(toolName: "Bash", ruleContent: "touch probe.txt"))

        #expect(events[4] == .toolResult(ToolResult(toolUseID: "toolu_01N33SeuUwRaWn1bMThgcS4g", isError: false, text: "(Bash completed with no output)")))
        guard case let .permissionDenied(denial) = events[5] else { Issue.record("拒否が読めない: \(events[5])"); return }
        #expect(denial.toolName == "Bash")
        #expect(events[6] == .assistantText("done"))

        guard case let .turnFinished(result) = events[7] else { Issue.record("result が読めない: \(events[7])"); return }
        #expect(result.isError == false)
        #expect(result.text == "done")
        #expect(result.costUSD == 0.00580371)
        #expect(events.count == 8)
    }

    @Test func 承認要求は元の入力を持ち越す() throws {
        let line = try fixtureLines()[3]
        let pending = try #require(EventDecoder.decode(line).pendingApprovalInput)
        #expect(pending.requestID == "a613bd70-5004-4055-bb48-b80aeb3b418a")
        let data = try #require(pending.input)
        let input = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(input["command"] == "touch probe.txt")
    }

    @Test func 入力がオブジェクトでない承認要求は入力を持ち越さない() throws {
        let line = #"{"type":"control_request","request_id":"r9","request":{"subtype":"can_use_tool","tool_name":"Bash","input":"rm"}}"#
        let decoded = EventDecoder.decode(Data(line.utf8))
        let pending = try #require(decoded.pendingApprovalInput)
        #expect(pending.requestID == "r9")
        #expect(pending.input == nil)
        #expect(decoded.events.count == 1)
    }

    @Test func 知らないtypeは無視し読めない行は残す() {
        #expect(EventDecoder.decode(Data(#"{"type":"rate_limit_event"}"#.utf8)).events.isEmpty)
        #expect(EventDecoder.decode(Data("not json".utf8)).events == [.undecodable("not json")])
    }

    @Test func サブエージェントの出力は本体に混ぜない() {
        let line = #"{"type":"assistant","parent_tool_use_id":"toolu_x","message":{"content":[{"type":"text","text":"sub"}]}}"#
        #expect(EventDecoder.decode(Data(line.utf8)).events.isEmpty)
    }
}

@Suite struct ControlResponseDecodingTests {
    func decode(_ json: String) -> [EngineEvent] { EventDecoder.decode(Data(json.utf8)).events }

    @Test func initializeの応答からコマンドの一覧を読む() {
        let events = decode(#"{"type":"control_response","response":{"subtype":"success","request_id":"r1","response":{"commands":[{"name":"doc-build","description":"資料","argumentHint":"(任意)"},{"name":"config","description":"Set","argumentHint":"key=value","builtin":true}],"models":[]}}}"#)
        #expect(events == [.commandsListed([
            SlashCommand(name: "doc-build", description: "資料", argumentHint: "(任意)"),
            SlashCommand(name: "config", description: "Set", argumentHint: "key=value", isBuiltin: true),
        ])])
    }

    @Test func mcp_statusの応答からサーバの状態を読む() {
        let events = decode(#"{"type":"control_response","response":{"subtype":"success","request_id":"r2","response":{"mcpServers":[{"name":"freee","status":"connected","tools":[{"name":"a"},{"name":"b"}]},{"name":"claude.ai Slack","status":"needs-auth"},{"name":"redmine","status":"failed","error":"Connection closed"}]}}}"#)
        #expect(events == [.mcpStatus([
            MCPServerStatus(name: "freee", state: .connected, toolCount: 2),
            MCPServerStatus(name: "claude.ai Slack", state: .needsAuth),
            MCPServerStatus(name: "redmine", state: .failed, error: "Connection closed"),
        ])])
    }

    @Test func commands_changedも一覧として読む() {
        let events = decode(#"{"type":"system","subtype":"commands_changed","commands":[{"name":"echo-test","description":"Test (project)","argumentHint":"<word>"}]}"#)
        #expect(events == [.commandsListed([SlashCommand(name: "echo-test", description: "Test (project)", argumentHint: "<word>")])])
    }

    @Test func アシスタントの文と一緒に読んだ文脈の量を流す() {
        let events = decode(#"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"hi"}],"usage":{"input_tokens":5,"cache_read_input_tokens":13402,"cache_creation_input_tokens":7270,"output_tokens":13}}}"#)
        #expect(events == [.assistantText("hi"), .contextUsage(5 + 13402 + 7270)])
    }

    @Test func 結果の種類を読み予算切れを見分ける() throws {
        let events = decode(#"{"type":"result","subtype":"error_max_budget_usd","is_error":true,"session_id":"s","total_cost_usd":2.01,"result":""}"#)
        guard case let .turnFinished(result) = try #require(events.first) else { Issue.record("result が読めない"); return }
        #expect(result.hitBudgetLimit)
        #expect(result.costUSD == 2.01)
    }

    @Test func モデルと権限モードの切り替えの答えを読む() {
        #expect(decode(#"{"type":"control_response","response":{"subtype":"success","request_id":"a","response":{"model":"claude-sonnet-5-5"}}}"#) == [.modelChanged("claude-sonnet-5-5")])
        #expect(decode(#"{"type":"control_response","response":{"subtype":"success","request_id":"b","response":{"mode":"plan"}}}"#) == [.permissionModeChanged("plan")])
        #expect(decode(#"{"type":"system","subtype":"status","status":null,"permissionMode":"acceptEdits","session_id":"s"}"#) == [.permissionModeChanged("acceptEdits")])
        #expect(decode(#"{"type":"control_response","response":{"subtype":"error","request_id":"c","error":"Model 'bogus' not found"}}"#) == [.controlFailed("Model 'bogus' not found")])
    }

    @Test func 中身の無い応答は流さない() {
        #expect(decode(#"{"type":"control_response","response":{"subtype":"success","request_id":"r4","response":{}}}"#).isEmpty)
    }

    @Test func compact_の区切りは前後のトークン数を読む() {
        // 2026-10-31 に本物の claude で取った /compact の出力
        let line = #"{"type":"system","subtype":"compact_boundary","session_id":"s","compact_metadata":{"trigger":"manual","pre_tokens":18839,"post_tokens":5712,"duration_ms":5507}}"#
        #expect(decode(line) == [.compacted(preTokens: 18839, postTokens: 5712)])
        #expect(decode(#"{"type":"system","subtype":"compact_boundary","session_id":"s"}"#) == [.compacted(preTokens: nil, postTokens: nil)])
    }

    @Test func 結果のモデルを呼んだ回数を読む() {
        // 2026-10-31 に本物の claude で取った /compact の result
        let events = decode(#"{"type":"result","subtype":"success","is_error":false,"num_turns":0,"result":"","session_id":"s","total_cost_usd":0.0028}"#)
        guard case let .turnFinished(result) = events.first else { Issue.record("result が読めない: \(events)"); return }
        #expect(result.numTurns == 0)
        #expect(result.isLocalCommand)
    }

    @Test func 常に許可の候補は絞らずにそのまま返す() {
        // 丸ごと許してよいツールかの判定はホストの方針（HQ は PermissionRules.applyingPolicy で絞る）
        let line = #"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"rm -rf x"},"permission_suggestions":[{"type":"addRules","behavior":"allow","rules":[{"toolName":"Bash"}]}]}}"#
        guard case let .approvalRequested(request) = EventDecoder.decode(Data(line.utf8)).events.first else {
            Issue.record("承認要求として読めない")
            return
        }
        #expect(request.suggestedRule == PermissionRule(toolName: "Bash"))
    }

    /// 乱択入力のテストで見つけた入力（足すと桁あふれするトークン数で落ちていた）を、固定の例として残す
    @Test func 桁あふれするトークン数でも落ちずIntの上限にとどめる() {
        #expect(EventDecoder.contextTokens(["input_tokens": Int.max, "cache_read_input_tokens": 1]) == Int.max)
        #expect(EventDecoder.contextTokens(["input_tokens": Int.min, "cache_read_input_tokens": -1]) == nil)
    }

    /// レビューで見つけた入力（-1e400 は -inf として読め、書き戻すと ObjC の例外で落ちていた）を、固定の例として残す
    @Test func 無限大の数を含む入力でも落ちず承認の入力は持ち越さない() throws {
        let tool = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"X","input":{"n":-1e400}}]}}"#
        #expect(EventDecoder.decode(Data(tool.utf8)).events == [.toolUse(ToolUse(id: "t", name: "X", summary: ""))])
        let approval = #"{"type":"control_request","request_id":"r","request":{"subtype":"can_use_tool","tool_name":"Bash","description":"d","input":{"command":"ls","timeout":-1e400}}}"#
        let decoded = EventDecoder.decode(Data(approval.utf8))
        #expect(try #require(decoded.pendingApprovalInput).input == nil)
        let result = #"{"type":"result","session_id":"s","total_cost_usd":-1e400}"#
        guard case let .turnFinished(turn)? = EventDecoder.decode(Data(result.utf8)).events.first else { Issue.record("result が読めない"); return }
        #expect(turn.costUSD == nil)
    }
}
