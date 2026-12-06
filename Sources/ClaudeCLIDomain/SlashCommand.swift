import Foundation

/// claude が受け付ける `/` コマンド（スキルと組み込みのコマンド）。`initialize` の応答と `commands_changed` から来る
public struct SlashCommand: Equatable, Sendable, Identifiable {
    public var name: String
    public var description: String
    public var argumentHint: String
    public var isBuiltin: Bool

    public var id: String { name }

    public init(name: String, description: String, argumentHint: String = "", isBuiltin: Bool = false) {
        self.name = name
        self.description = description
        self.argumentHint = argumentHint
        self.isBuiltin = isBuiltin
    }
}

/// MCP サーバ 1 つの状態（`mcp_status` の応答）
public struct MCPServerStatus: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        case connected
        case needsAuth
        case failed
        case pending
        case disabled
        case other(String)

        public init(raw: String) {
            switch raw {
            case "connected": self = .connected
            case "needs-auth": self = .needsAuth
            case "failed": self = .failed
            case "pending": self = .pending
            case "disabled": self = .disabled
            default: self = .other(raw)
            }
        }
    }

    public var name: String
    public var state: State
    public var error: String?
    public var toolCount: Int

    public var id: String { name }

    public init(name: String, state: State, error: String? = nil, toolCount: Int = 0) {
        self.name = name
        self.state = state
        self.error = error
        self.toolCount = toolCount
    }
}

/// 作業ディレクトリで使えるコマンドと MCP。会話を始める前に claude を短く起動して問い合わせる
public struct BotCapabilities: Equatable, Sendable {
    public var commands: [SlashCommand]
    public var mcpServers: [MCPServerStatus]

    public init(commands: [SlashCommand], mcpServers: [MCPServerStatus]) {
        self.commands = commands
        self.mcpServers = mcpServers
    }
}
