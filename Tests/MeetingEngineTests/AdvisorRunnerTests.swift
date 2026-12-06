import Foundation
@testable import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain

@Suite struct AdvisorStreamParserTests {
    @Test func 許した道具だけなら読み進め結果で終わる() {
        var p = AdvisorStreamParser(stage: .chat)
        #expect(p.consume(Data(FakeClaude.initLine(tools: []).utf8)) == .next)
        #expect(p.consume(Data(FakeClaude.result("題\n本文", cost: 0.2).utf8)) == .done(.success(AdvisorRun(text: "題\n本文", costUSD: 0.2))))
    }

    @Test func 許していない道具かMCPがあれば止める() {
        var p = AdvisorStreamParser(stage: .chat)
        #expect(p.consume(Data(FakeClaude.initLine(tools: ["Bash"], mcp: ["claude.ai Microsoft 365"]).utf8))
            == .done(.failure(.disallowedTools(["Bash", "mcp:claude.ai Microsoft 365"]), costUSD: 0)))
    }

    @Test func 失敗の結果は種類と費用を返す() {
        var p = AdvisorStreamParser(stage: .chat)
        #expect(p.consume(Data(FakeClaude.initLine(tools: []).utf8)) == .next)
        #expect(p.consume(Data(FakeClaude.result("", cost: 0.3, error: true, subtype: "error_max_budget_usd").utf8)) == .done(.failure(.budget, costUSD: 0.3)))
    }

    @Test func initが来ないまま結果や応答が来たら止める() {
        var p = AdvisorStreamParser(stage: .chat)
        #expect(p.consume(Data(FakeClaude.result("{}", cost: 0.02).utf8)) == .done(.failure(.initUnverified, costUSD: 0.02)))
        var q = AdvisorStreamParser(stage: .liveChat)
        let use = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/p/README.md"}}]}}"#
        #expect(q.consume(Data(use.utf8)) == .done(.failure(.initUnverified, costUSD: 0)))
        var r = AdvisorStreamParser(stage: .chat)
        let text = #"{"type":"assistant","message":{"content":[{"type":"text","text":"こんにちは"}]}}"#
        #expect(r.consume(Data(text.utf8)) == .done(.failure(.initUnverified, costUSD: 0)))
    }

    @Test func 道具かMCPのサーバの一覧が無いinitは通さない() {
        let noTools = #"{"type":"system","subtype":"init","session_id":"s1","mcp_servers":[]}"#
        let noServers = #"{"type":"system","subtype":"init","session_id":"s1","tools":[]}"#
        for line in [noTools, noServers] {
            var p = AdvisorStreamParser(stage: .chat)
            #expect(p.consume(Data(line.utf8)) == .done(.failure(.initUnverified, costUSD: 0)))
        }
        // 両方あれば空でも通す
        var ok = AdvisorStreamParser(stage: .chat)
        #expect(ok.consume(Data(#"{"type":"system","subtype":"init","tools":[],"mcp_servers":[]}"#.utf8)) == .next)
    }

    @Test func 時間の上限を過ぎたら流れを捨てて失敗にする() async throws {
        let launch = AdvisorLaunch.make(stage: .liveChat, claudePath: "/bin/claude", homeDirectory: "/h", emptyDirectory: URL(fileURLWithPath: "/tmp"), environment: [:])
        let terminated = Collected<AdvisorStage?>()
        let outcome = try await AdvisorRunner.run(stage: .liveChat, launch: launch, prompt: "p", process: FakeClaude.hanging(terminated: terminated), timeout: .milliseconds(50))
        // 費用は分からないので、その段の上限額を使ったとみなす
        #expect(outcome == .failure(.timeout, costUSD: AdvisorStage.liveChat.spec.maxBudgetUSD))
        #expect(await eventually { terminated.values.count == 1 })
    }

    @Test func 段ごとに時間の上限がある() {
        #expect(AdvisorStage.allCases == [.chat, .liveChat, .glossaryCandidates])
        #expect(AdvisorStage.glossaryCandidates.spec.model == .haiku && AdvisorStage.glossaryCandidates.spec.maxBudgetUSD == 1)
        #expect(AdvisorStage.chat.spec == AdvisorStageSpec(model: .opus, tools: [], maxBudgetUSD: 10, timeoutSeconds: 300, outputSchema: AdvisorOutputSchema.chatMeeting))
        #expect(AdvisorStage.liveChat.spec.timeoutSeconds == 120)
    }

    @Test func 結果が来ないまま終われば起動の失敗() async throws {
        let launch = AdvisorLaunch.make(stage: .liveChat, claudePath: "/bin/claude", homeDirectory: "/h", emptyDirectory: URL(fileURLWithPath: "/tmp"), environment: [:])
        let fake = FakeClaude { _, _ in [FakeClaude.initLine(tools: [])] }
        let outcome = try await AdvisorRunner.run(stage: .liveChat, launch: launch, prompt: "p", process: fake.process)
        #expect(outcome == .failure(.launch, costUSD: 0))
    }
}

/// 本物のプロセスを起動する口（claude ではなく無害なコマンドで通す）
@Suite struct AdvisorLiveProcessTests {
    func launch(_ path: String, _ arguments: [String] = []) -> AdvisorLaunch {
        AdvisorLaunch(executableURL: URL(fileURLWithPath: path), arguments: arguments, workingDirectory: FileManager.default.temporaryDirectory, environment: [:])
    }

    @Test func 標準入力に書いて閉じると行を流して終わる() async throws {
        var lines: [String] = []
        for try await line in AdvisorRunner.liveProcess(launch("/bin/cat"), "{\"a\":1}\n{\"b\":2}\n") {
            lines.append(String(decoding: line, as: UTF8.self))
        }
        #expect(lines == [#"{"a":1}"#, #"{"b":2}"#])
    }

    @Test func 流れを捨てるとプロセスを止める() async throws {
        let temp = try TempRoot()
        let pidFile = temp.url.appending(path: "pid")
        let stream = AdvisorRunner.liveProcess(launch("/bin/sh", ["-c", "echo $$ > '\(pidFile.path)'; exec /bin/sleep 30"]), "")
        let reader = Task {
            for try await _ in stream {}
        }
        #expect(await eventually { (try? String(contentsOf: pidFile, encoding: .utf8))?.isEmpty == false })
        let pid = try #require(Int32((try String(contentsOf: pidFile, encoding: .utf8)).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) == 0)
        reader.cancel()
        _ = try? await reader.value
        #expect(await eventually { kill(pid, 0) != 0 }, "止めたあともプロセスが残っている")
    }

    @Test func 起動できなければ流れを失敗で閉じる() async {
        await #expect(throws: (any Error).self) {
            for try await _ in AdvisorRunner.liveProcess(launch("/nonexistent/claude"), "p") {}
        }
    }
}
