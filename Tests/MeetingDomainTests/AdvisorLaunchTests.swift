import Foundation
@testable import MeetingDomain
import Testing

@Suite struct AdvisorLaunchTests {
    let empty = URL(fileURLWithPath: "/tmp/hq-advisor-empty", isDirectory: true)
    let env = [
        "PATH": "/usr/bin",
        "CLAUDECODE": "1",
        "CLAUDE_CODE_ENTRYPOINT": "cli",
        "CLAUDE_CODE_SSE_PORT": "1234",
        "CLAUDE_CODE_PLUGIN_DIRS": "/Users/me/.claude/mods",
    ]

    func launch(_ stage: AdvisorStage) -> AdvisorLaunch {
        AdvisorLaunch.make(
            stage: stage, claudePath: "~/.local/bin/claude", homeDirectory: "/Users/me",
            emptyDirectory: empty, environment: env
        )
    }

    func expected(tools: String, model: String, budget: String) -> [String] {
        [
            "-p", "--output-format", "stream-json", "--verbose", "--strict-mcp-config",
            "--setting-sources", "", "--restricted", "--permission-prompts", "none", "--no-session-persistence",
            "--tools", tools, "--model", model, "--max-budget-usd", budget,
        ]
    }

    @Test func 質問はOpusで道具なしを空のフォルダで動き形を渡す() throws {
        let l = launch(.chat)
        #expect(l.arguments == expected(tools: "", model: "opus", budget: "10.0") + ["--json-schema", AdvisorOutputSchema.chatMeeting])
        #expect(l.workingDirectory == empty)
        #expect(l.executableURL.path == "/Users/me/.local/bin/claude")
        #expect(launch(.liveChat).arguments == expected(tools: "", model: "opus", budget: "10.0") + ["--json-schema", AdvisorOutputSchema.chatMeeting])
    }

    @Test func MCPの定義と承認の口は付けない() throws {
        for stage in AdvisorStage.allCases {
            let args = launch(stage).arguments
            #expect(args.contains("--mcp-config") == false)
            #expect(args.contains("--permission-prompt-tool") == false)
            #expect(args.contains("--input-format") == false)
        }
    }

    @Test func 親の印と自作のmodを外し自動メモリを切る() throws {
        let e = launch(.chat).environment
        #expect(e == ["PATH": "/usr/bin", "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1"])
    }

    @Test func チルダの展開() {
        #expect(AdvisorLaunch.expandTilde("~", home: "/h") == "/h")
        #expect(AdvisorLaunch.expandTilde("~/a", home: "/h") == "/h/a")
        #expect(AdvisorLaunch.expandTilde("/usr/bin/claude", home: "/h") == "/usr/bin/claude")
    }

    @Test func initは道具もMCPも無いときだけ通す() {
        #expect(AdvisorInitCheck.check(tools: [], stage: .chat) == .allowed)
        #expect(AdvisorInitCheck.check(tools: ["StructuredOutput"], stage: .chat) == .allowed)
        #expect(AdvisorInitCheck.check(tools: ["WebFetch", "Bash"], stage: .chat) == .disallowed(["WebFetch", "Bash"]))
        #expect(AdvisorInitCheck.check(tools: [], mcpServers: ["voix"], stage: .liveChat) == .disallowed(["mcp:voix"]))
    }

    @Test func 質問の形はJSONとして読め参照は指示どおり5個まで() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(AdvisorOutputSchema.chatMeeting.utf8)) as? [String: Any])
        let refs = try #require((object["properties"] as? [String: Any])?["refs"] as? [String: Any])
        #expect(refs["maxItems"] as? Int == 5)
    }
}
