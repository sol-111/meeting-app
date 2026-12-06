import ClaudeCLIDomain
import Foundation
import os
import Synchronization

/// 会話を始めずに claude を短く起動し、使える `/` コマンドと MCP の状態だけを受け取って止める。
/// 依頼を送らないので料金はかからない
public enum ClaudeProbe {
    /// 全体の上限。MCP の起動が遅い（nix 経由など）と pending のまま残るので、上限で打ち切って今の状態を返す
    static let timeout: Duration = .seconds(20)
    /// pending のサーバが残っているときに問い合わせ直す間隔
    static let retryInterval: Duration = .seconds(1)

    public static func run(launch: ClaudeLaunch, logger: Logger = ClaudeCLILog.logger("ClaudeSession")) async throws -> BotCapabilities {
        let session = ClaudeSession(launch: launch, logger: logger)
        try session.start()
        defer { session.terminate() }

        // 上限で打ち切ったときに、そこまでに受け取った分を返すため外に置く
        // Mutex は Swift 6.3 で task へ渡すと SendingClosureRisksDataRace になるため、Sendable な値型のロックを使う
        let latest = OSAllocatedUnfairLock<(commands: [SlashCommand]?, servers: [MCPServerStatus]?)>(initialState: (nil, nil))
        let finished = try await withThrowingTaskGroup(of: BotCapabilities?.self) { group in
            group.addTask {
                var commands: [SlashCommand]?
                var servers: [MCPServerStatus]?
                for await event in session.events {
                    switch event {
                    case let .commandsListed(list):
                        commands = list
                        latest.withLock { $0.commands = list }
                        try session.requestMCPStatus()
                    case let .mcpStatus(list):
                        servers = list
                        latest.withLock { $0.servers = list }
                        if list.contains(where: { $0.state == .pending }) {
                            try await Task.sleep(for: retryInterval)
                            try session.requestMCPStatus()
                        }
                    case let .exited(status):
                        guard let commands else {
                            throw ClaudeCLIError("claude に問い合わせられませんでした", detail: "code \(status.code)")
                        }
                        return BotCapabilities(commands: commands, mcpServers: servers ?? [])
                    default:
                        break
                    }
                    if let commands, let servers, !servers.contains(where: { $0.state == .pending }) {
                        return BotCapabilities(commands: commands, mcpServers: servers)
                    }
                }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        if let finished { return finished }
        let partial = latest.withLock { $0 }
        guard let commands = partial.commands else {
            throw ClaudeCLIError("claude への問い合わせが時間内に終わりませんでした")
        }
        return BotCapabilities(commands: commands, mcpServers: partial.servers ?? [])
    }
}
