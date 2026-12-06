import Foundation

/// `claude -p` の出力を、画面が扱う粒度に変えたもの。生の JSON はエンジン（ClaudeEngine。5c から ClaudeCLIKit）の外に出さない。
public enum EngineEvent: Equatable, Sendable {
    case initialized(EngineInfo)
    /// `--include-partial-messages` の文字の差分（逐次描画用）
    case textDelta(String)
    /// 確定したアシスタントの文
    case assistantText(String)
    case toolUse(ToolUse)
    case toolResult(ToolResult)
    /// 人の判断を待つ操作（`can_use_tool`）
    case approvalRequested(ApprovalRequest)
    /// 承認を経ずに拒否された操作（権限ルールの deny など）
    case permissionDenied(PermissionDenial)
    case turnFinished(TurnResult)
    /// 標準エラー出力の 1 行
    case stderr(String)
    /// 読めなかった行。黙って捨てずに画面とログに残す
    case undecodable(String)
    case exited(ExitStatus)
    /// 使える `/` コマンドの一覧（`initialize` の応答・`commands_changed`）。組み込みも全部入っている
    case commandsListed([SlashCommand])
    /// MCP サーバの状態（`mcp_status` の応答）
    case mcpStatus([MCPServerStatus])
    /// 直近の API 呼び出しで読んだ文脈の量（input + cache の読み書き）
    case contextUsage(Int)
    /// プランの使用量（`rate_limit_event`）
    case planUsage(PlanUsage)
    /// 裏で動いているもの（`background_tasks_changed`。全体が届く）
    case backgroundTasks([BackgroundJob])
    /// `/compact` で文脈をまとめた（前後のトークン数。返事の文は来ない）
    case compacted(preTokens: Int?, postTokens: Int?)
    /// 会話の中でモデルを変えた（`set_model` の応答）
    case modelChanged(String)
    /// 権限モードが変わった（`set_permission_mode` の応答・`status`）
    case permissionModeChanged(String)
    /// 制御の要求が断られた
    case controlFailed(String)
}

extension EngineEvent {
    /// 標準エラーの 1 行か（出力が途絶えたかの判定では数えない）
    public var isStderr: Bool {
        if case .stderr = self { return true }
        return false
    }
}

public struct EngineInfo: Equatable, Sendable {
    public var sessionID: SessionID
    public var model: String
    public var permissionMode: String
    public var workingDirectory: String
    public var cliVersion: String?

    public init(sessionID: SessionID, model: String, permissionMode: String, workingDirectory: String, cliVersion: String?) {
        self.sessionID = sessionID
        self.model = model
        self.permissionMode = permissionMode
        self.workingDirectory = workingDirectory
        self.cliVersion = cliVersion
    }
}

public struct ToolUse: Equatable, Sendable {
    public var id: String
    public var name: String
    /// 入力の要約（Bash ならコマンド、Edit ならファイルパス）
    public var summary: String

    public init(id: String, name: String, summary: String) {
        self.id = id
        self.name = name
        self.summary = summary
    }
}

public struct ToolResult: Equatable, Sendable {
    public var toolUseID: String
    public var isError: Bool
    public var text: String

    public init(toolUseID: String, isError: Bool, text: String) {
        self.toolUseID = toolUseID
        self.isError = isError
        self.text = text
    }
}

public struct ApprovalRequest: Equatable, Sendable, Identifiable {
    /// control_request の request_id。応答に使う
    public var id: String
    public var toolName: String
    public var toolUseID: String?
    /// ツール側の説明（Bash の description など）
    public var summary: String
    /// 入力の整形済み JSON（画面で確かめる用）
    public var inputPreview: String
    public var blockedPath: String?
    /// CLI が付けてきた許可の規則の候補（`permission_suggestions` の `addRules`）。「常に許可」はこれだけを使う
    public var suggestedRule: PermissionRule?
    /// AskUserQuestion の質問。あれば承認ではなく、選んで答えるカードを出す
    public var questions: [UserQuestion]?

    public init(
        id: String,
        toolName: String,
        toolUseID: String?,
        summary: String,
        inputPreview: String,
        blockedPath: String?,
        suggestedRule: PermissionRule? = nil,
        questions: [UserQuestion]? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.toolUseID = toolUseID
        self.summary = summary
        self.inputPreview = inputPreview
        self.blockedPath = blockedPath
        self.suggestedRule = suggestedRule
        self.questions = questions
    }
}

public enum ApprovalDecision: Equatable, Sendable {
    case allow
    /// 許可し、同じ規則を今のセッションにも足す（設定の権限 JSON に書くのは呼び出し側）
    case allowAlways(PermissionRule)
    /// AskUserQuestion に答える（質問の文 → 答え）。元の入力に `answers` を足して許可する
    case answer([String: String])
    case deny(reason: String)
}

public struct PermissionDenial: Equatable, Sendable {
    public var toolName: String
    public var message: String

    public init(toolName: String, message: String) {
        self.toolName = toolName
        self.message = message
    }
}

public struct TurnResult: Equatable, Sendable {
    public var sessionID: SessionID
    public var isError: Bool
    public var text: String
    /// 会話の累計（`total_cost_usd`。`--resume` すると前のプロセスの分から数え続ける）。ターンの費用ではない
    public var costUSD: Double?
    public var durationMS: Int?
    /// `success` / `error_max_budget_usd` / `error_during_execution` など
    public var subtype: String?
    /// モデルを呼んだ回数（`num_turns`）。`/compact` `/context` `/model` のように CLI の中で済んだターンは 0
    public var numTurns: Int?

    public init(sessionID: SessionID, isError: Bool, text: String, costUSD: Double?, durationMS: Int?, subtype: String? = nil, numTurns: Int? = nil) {
        self.sessionID = sessionID
        self.isError = isError
        self.text = text
        self.costUSD = costUSD
        self.durationMS = durationMS
        self.subtype = subtype
        self.numTurns = numTurns
    }

    /// CLI の中で済んだ `/` コマンドのターン（ホストはターンとして扱わない）
    public var isLocalCommand: Bool { !isError && numTurns == 0 }

    public var hitBudgetLimit: Bool { subtype == "error_max_budget_usd" }
}

public struct ExitStatus: Equatable, Sendable {
    public var code: Int32
    /// シグナルで終わったか（SIGINT / SIGTERM で止めたとき）
    public var bySignal: Bool

    public init(code: Int32, bySignal: Bool) {
        self.code = code
        self.bySignal = bySignal
    }

    public var isClean: Bool { code == 0 && !bySignal }
}
