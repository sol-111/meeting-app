import Foundation
import MCPKit
import MeetingDomain
import MeetingEngine
import MeetingMCP

// 会議の記録を読むだけの MCP サーバ（標準入出力）。Claude Code・Claude Desktop・HQ のボットなど、どの MCP クライアントからも使える。
// 標準出力には MCP の応答だけを書く（ログは標準エラー）。置き場は Meeting と同じ（引数で別の置き場を渡せる。テスト用）
// 使い方: claude mcp add --transport stdio --scope user meeting -- <Meeting.app/Contents/MacOS/meeting-mcp の絶対パス>
// （docs/decisions/2026-11-26_meeting-app.md「MCP で会議を渡す」）

let root = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/bakupu-hq/Meetings", directoryHint: .isDirectory)
let store = MeetingStore(root: root)

func log(_ text: String) {
    FileHandle.standardError.write(Data("[meeting-mcp] \(text)\n".utf8))
}

func text(_ id: String, _ file: MeetingFile) throws -> String? {
    guard store.exists(id, file) else { return nil }
    return String(decoding: try store.read(id, file), as: UTF8.self)
}

let archive = MeetingArchive(
    meetings: { store.list() },
    transcript: { id, source in try text(id, source == .final ? .transcript : .liveTranscript) },
    glossary: {
        do {
            return try store.glossary()
        } catch {
            log("用語の辞書を読めないので、辞書なしで読みます")
            return Glossary()
        }
    },
    transcriptEdits: { id in try store.transcriptEdits(id) }
)

func callTool(_ name: String, _ arguments: JSONValue) async -> (text: String, isError: Bool) {
    do {
        return (try MeetingTools.handle(name, arguments, archive: archive), false)
    } catch {
        log("\(name): \(error.localizedDescription)")
        return (error.localizedDescription, true)
    }
}

while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    if let reply = await MCPServer.respond(to: line, server: MeetingTools.server, tools: MeetingTools.definitions, call: callTool) {
        FileHandle.standardOutput.write(Data((reply + "\n").utf8))
    }
}
