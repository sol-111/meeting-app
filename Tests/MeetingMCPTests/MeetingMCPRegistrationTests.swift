import Foundation
@testable import MeetingMCP
import Testing

@Suite struct MeetingMCPRegistrationTests {
    @Test func アプリの隣のサーバを登録するコマンドと設定() throws {
        let app = URL(fileURLWithPath: "/Applications/Meeting.app/Contents/MacOS/BakupuMeeting")
        let server = MeetingMCPRegistration.executable(besideApp: app)
        #expect(server.path == "/Applications/Meeting.app/Contents/MacOS/meeting-mcp")
        #expect(MeetingMCPRegistration.claudeCodeCommand(executable: server.path)
            == "claude mcp add --transport stdio --scope user meeting -- /Applications/Meeting.app/Contents/MacOS/meeting-mcp")
        #expect(MeetingMCPRegistration.claudeCodeCommand(executable: "/Users/a b/it's/meeting-mcp")
            == #"claude mcp add --transport stdio --scope user meeting -- '/Users/a b/it'\''s/meeting-mcp'"#)
        let config = MeetingMCPRegistration.desktopConfig(executable: "/x/meeting-mcp")
        let decoded = try JSONDecoder().decode([String: [String: [String: String]]].self, from: Data(config.utf8))
        #expect(decoded == ["mcpServers": ["meeting": ["command": "/x/meeting-mcp"]]])
        #expect(MeetingMCPRegistration.shellQuoted("") == "''")
        #expect(MeetingMCPRegistration.shellQuoted("/日本語/x") == "'/日本語/x'")
    }
}
