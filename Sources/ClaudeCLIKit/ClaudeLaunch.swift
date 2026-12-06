import Foundation

/// `claude` の起動内容（実行ファイル・引数・作業ディレクトリ・環境）。組み立ては純粋関数にしてテストで固定する。
///
/// `claude -p` を会話として動かすのに必ず要る引数は `baseArguments` が持つ（docs/decisions/2026-10-29_bot-app-swift.md「エンジンの起動」のスパイク結果）:
/// - stream-json の入出力と `--include-partial-messages`（逐次描画）
/// - `--permission-mode` を付けないと user 設定の `defaultMode`（auto）を継ぎ、承認なしで操作が走る
/// - `--permission-prompt-tool stdio` が無いと承認要求が host に届かず、黙って拒否される
/// - `--setting-sources` で読む設定を絞る（user 設定の hooks・plugins・`defaultMode` を読ませない）
public struct ClaudeLaunch: Equatable, Sendable {
    public var executableURL: URL
    public var arguments: [String]
    public var workingDirectory: URL
    public var environment: [String: String]

    public init(executableURL: URL, arguments: [String], workingDirectory: URL, environment: [String: String]) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
    }

    /// 会話として動かすのに必ず要る引数
    public static func baseArguments(permissionMode: String, settingSources: String?) -> [String] {
        var args = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-mode", permissionMode,
            "--permission-prompt-tool", "stdio",
        ]
        if let settingSources { args += ["--setting-sources", settingSources] }
        return args
    }

    /// user の MCP の定義（`~/.claude.json` の `mcpServers`）。`--setting-sources` で user 設定を外すと一緒に消えるので、
    /// `--mcp-config` で渡し直すときに使う。無ければ nil
    public static func userMCPConfigPath(homeDirectory: String, fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String? {
        let path = homeDirectory + "/.claude.json"
        return fileExists(path) ? path : nil
    }

    /// 親（Claude Code の中から起動したとき等）の印を子に渡さない。
    public static let strippedEnvironmentKeys: Set<String> = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"]

    public static func childEnvironment(_ env: [String: String]) -> [String: String] {
        env.filter { !strippedEnvironmentKeys.contains($0.key) }
    }

    public static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }
}
