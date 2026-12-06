import Foundation

/// MCP クライアントへの登録の仕方（Meeting の設定の「MCP」と使い方に出す）
public enum MeetingMCPRegistration {
    public static let executableName = "meeting-mcp"
    public static let serverName = "meeting"

    /// アプリの実行ファイルと同じフォルダ（`Meeting.app/Contents/MacOS`）に置いた meeting-mcp
    public static func executable(besideApp appExecutable: URL) -> URL {
        appExecutable.deletingLastPathComponent().appending(path: executableName, directoryHint: .notDirectory)
    }

    /// Claude Code に利用者の範囲で足すコマンド
    public static func claudeCodeCommand(executable path: String) -> String {
        "claude mcp add --transport stdio --scope user \(serverName) -- \(shellQuoted(path))"
    }

    /// Claude Desktop などの `mcpServers` に書く JSON
    public static func desktopConfig(executable path: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let config = ["mcpServers": [serverName: ["command": path]]]
        do {
            return String(decoding: try encoder.encode(config), as: UTF8.self)
        } catch {
            return #"{"mcpServers":{}}"#
        }
    }

    /// 空白や記号を含むパスでも 1 つの引数になるように、単引用符で囲む（中の単引用符は '\'' にする）
    static func shellQuoted(_ text: String) -> String {
        let plain = text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-+@:".contains($0)) }
        guard !plain || text.isEmpty else { return text }
        return "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
