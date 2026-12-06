import ClaudeCLIDomain
@testable import ClaudeCLIKit
import Foundation
import Testing

func line(_ s: String) -> Data { Data(s.utf8) }

let initLine = #"{"type":"system","subtype":"init","tools":[],"mcp_servers":[],"session_id":"s"}"#
func resultLine(_ text: String, error: Bool = false, subtype: String = "success") -> String {
    #"{"type":"result","subtype":"\#(subtype)","is_error":\#(error),"result":"\#(text)","session_id":"s","total_cost_usd":0.01,"duration_ms":10,"num_turns":1}"#
}

@Suite struct OneShotLaunchTests {
    @Test func 設定とMCPと承認と会話の保存を外し道具を絞る() {
        let spec = OneShotSpec(model: "haiku", tools: [], maxBudgetUSD: 0.1, timeout: .seconds(5))
        let args = OneShotLaunch.arguments(spec)
        #expect(args.first == "-p")
        for flag in ["--strict-mcp-config", "--restricted", "--no-session-persistence", "--verbose"] {
            #expect(args.contains(flag))
        }
        #expect(args.split(separator: "--tools").last?.first == "")
        #expect(args.split(separator: "--setting-sources").last?.first == "")
        #expect(args.split(separator: "--permission-prompts").last?.first == "none")
        #expect(args.split(separator: "--max-budget-usd").last?.first == "0.1")
        #expect(OneShotLaunch.arguments(OneShotSpec(model: "x", tools: ["Read", "Grep"], maxBudgetUSD: 1, timeout: .seconds(1))).contains("Read,Grep"))
    }

    @Test func 子の環境から親の印と自作のmodを外し自動メモリを止める() {
        let env = OneShotLaunch.childEnvironment(["CLAUDECODE": "1", "CLAUDE_CODE_PLUGIN_DIRS": "/x", "PATH": "/bin"])
        #expect(env == ["PATH": "/bin", "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1"])
        let launch = OneShotLaunch.make(spec: OneShotSpec(model: "haiku", maxBudgetUSD: 0.1, timeout: .seconds(1)), claudePath: "~/bin/claude", homeDirectory: "/h", directory: URL(fileURLWithPath: "/tmp"), environment: [:])
        #expect(launch.executableURL.path == "/h/bin/claude")
        #expect(launch.workingDirectory.path == "/tmp")
    }
}

@Suite struct OneShotParserTests {
    @Test func initで道具とMCPを確かめてから結果を受け取る() {
        var p = OneShotParser(allowedTools: [])
        #expect(p.consume(line(initLine)) == .next)
        #expect(p.consume(line(resultLine("ok"))) == .done(.success(text: "ok", costUSD: 0.01)))
    }

    @Test func 許していない道具やMCPがあれば止める() {
        var p = OneShotParser(allowedTools: ["Read"])
        let bad = #"{"type":"system","subtype":"init","tools":["Read","Bash"],"mcp_servers":[{"name":"x"}]}"#
        #expect(p.consume(line(bad)) == .done(.failure(.disallowedTools(["Bash", "mcp:x"]), costUSD: 0)))
        var q = OneShotParser(allowedTools: [])
        #expect(q.consume(line(#"{"type":"system","subtype":"init"}"#)) == .done(.failure(.initUnverified, costUSD: 0)))
    }

    @Test func initの前の結果と応答は受け取らない() {
        var p = OneShotParser(allowedTools: [])
        #expect(p.consume(line(resultLine("ok"))) == .done(.failure(.initUnverified, costUSD: 0.01)))
        var q = OneShotParser(allowedTools: [])
        let text = #"{"type":"assistant","message":{"content":[{"type":"text","text":"hi"}]},"session_id":"s"}"#
        #expect(q.consume(line(text)) == .done(.failure(.initUnverified, costUSD: 0)))
        #expect(q.consume(line("not json")) == .next)
    }

    @Test func エラーの結果は失敗にする() {
        var p = OneShotParser(allowedTools: [])
        _ = p.consume(line(initLine))
        #expect(p.consume(line(resultLine("", error: true, subtype: "error_max_budget_usd"))) == .done(.failure(.result("error_max_budget_usd"), costUSD: 0.01)))
        #expect(OneShotFailure.result("x").message.contains("x"))
        #expect(OneShotFailure.disallowedTools(["a"]).message.contains("a"))
        for failure in [OneShotFailure.initUnverified, .timeout, .launch] {
            #expect(failure.message.isEmpty == false)
        }
    }
}

@Suite struct ClaudeOneShotRunTests {
    let spec = OneShotSpec(model: "haiku", maxBudgetUSD: 0.1, timeout: .seconds(5))
    let launch = ClaudeLaunch(executableURL: URL(fileURLWithPath: "/bin/false"), arguments: [], workingDirectory: URL(fileURLWithPath: "/tmp"), environment: [:])

    static func fake(_ lines: [String], error: (any Error)? = nil, hang: Bool = false) -> OneShotProcess {
        { _, _ in
            AsyncThrowingStream { continuation in
                for l in lines { continuation.yield(Data(l.utf8)) }
                if hang { return }
                if let error { continuation.finish(throwing: error) } else { continuation.finish() }
            }
        }
    }

    @Test func 結果を返す() async throws {
        let outcome = try await ClaudeOneShot.run(spec: spec, launch: launch, prompt: "p", process: Self.fake([initLine, resultLine("ok")]))
        #expect(outcome == .success(text: "ok", costUSD: 0.01))
    }

    @Test func 起動できないか結果なしで終われば失敗() async throws {
        #expect(try await ClaudeOneShot.run(spec: spec, launch: launch, prompt: "p", process: Self.fake([], error: CocoaError(.fileNoSuchFile))) == .failure(.launch, costUSD: 0))
        #expect(try await ClaudeOneShot.run(spec: spec, launch: launch, prompt: "p", process: Self.fake([initLine])) == .failure(.launch, costUSD: 0))
    }

    @Test func 時間の上限を過ぎたら止める() async throws {
        let short = OneShotSpec(model: "haiku", maxBudgetUSD: 0.1, timeout: .milliseconds(50))
        #expect(try await ClaudeOneShot.run(spec: short, launch: launch, prompt: "p", process: Self.fake([initLine], hang: true)) == .failure(.timeout, costUSD: 0.1))
    }
}

@Suite struct OneShotLiveProcessTests {
    @Test func パイプより大きい指示を書き込みながら出力を行ごとに読む() async throws {
        let launch = ClaudeLaunch(executableURL: URL(fileURLWithPath: "/bin/cat"), arguments: [], workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory()), environment: [:])
        let body = String(repeating: "あ", count: 40_000)
        var lines: [String] = []
        for try await chunk in ClaudeOneShot.liveProcess(launch, "\(body)\nend") {
            lines.append(String(decoding: chunk, as: UTF8.self))
        }
        #expect(lines.count == 2)
        #expect(lines.first?.count == 40_000)
        #expect(lines.last == "end")
    }

    @Test func 起動できなければ投げる() async {
        let launch = ClaudeLaunch(executableURL: URL(fileURLWithPath: "/nonexistent/claude"), arguments: [], workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory()), environment: [:])
        await #expect(throws: (any Error).self) {
            for try await _ in ClaudeOneShot.liveProcess(launch, "x") {}
        }
    }
}

@Suite struct OneShotProcessBoxTests {
    @Test func SIGTERMを無視するプロセスは猶予のあとSIGKILLで止める() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "trap '' TERM; exec sleep 30"]
        let box = OneShotProcessBox(process, grace: .milliseconds(200))
        try box.run()
        try await Task.sleep(for: .milliseconds(100))
        box.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(box.isRunning)
        let deadline = ContinuousClock.now + .seconds(3)
        while box.isRunning, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(box.isRunning == false)
        box.stop()
    }
}
