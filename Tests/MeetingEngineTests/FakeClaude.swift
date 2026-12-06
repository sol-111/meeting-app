import Foundation
@testable import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain

/// 段ごとに決まった行を返す偽の claude（本物は呼ばない）。受け取った起動内容とプロンプトを記録する
final class FakeClaude: Sendable {
    struct Call: Sendable {
        var launch: AdvisorLaunch
        var prompt: String
    }

    private let calls = Mutex<[Call]>([])
    private let replies: @Sendable (AdvisorLaunch, String) -> [String]

    init(replies: @escaping @Sendable (AdvisorLaunch, String) -> [String]) {
        self.replies = replies
    }

    var recorded: [Call] { calls.withLock { $0 } }

    var process: AdvisorProcess {
        { launch, prompt in
            self.calls.withLock { $0.append(Call(launch: launch, prompt: prompt)) }
            let lines = self.replies(launch, prompt)
            return AsyncThrowingStream { c in
                for line in lines { c.yield(Data(line.utf8)) }
                c.finish()
            }
        }
    }

    static func initLine(tools: [String], mcp: [String] = []) -> String {
        let servers = mcp.map { #"{"name":"\#($0)","status":"connected"}"# }.joined(separator: ",")
        let names = tools.map { #""\#($0)""# }.joined(separator: ",")
        return #"{"type":"system","subtype":"init","session_id":"s1","model":"m","cwd":"/tmp","tools":[\#(names)],"mcp_servers":[\#(servers)]}"#
    }

    /// 結果を返さずに止められるまで待つ段（init の行だけ出す）。止められたら `terminated` に足す
    static func hanging(tools: [String] = [], terminated: Collected<AdvisorStage?>? = nil) -> AdvisorProcess {
        { launch, _ in
            AsyncThrowingStream { c in
                c.yield(Data(initLine(tools: tools).utf8))
                c.onTermination = { _ in terminated?.append(stage(of: launch)) }
            }
        }
    }

    static func result(_ text: String, cost: Double = 0.01, error: Bool = false, subtype: String = "success") -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [
            "type": "result", "subtype": subtype, "is_error": error, "result": text, "session_id": "s1", "total_cost_usd": cost,
        ])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// 段の見分け（`--model` と `--tools`）
    static func stage(of launch: AdvisorLaunch) -> AdvisorStage? {
        AdvisorStage.allCases.first { stage in
            let args = launch.arguments
            guard let m = args.firstIndex(of: "--model"), let t = args.firstIndex(of: "--tools"), let b = args.firstIndex(of: "--max-budget-usd"),
                  m + 1 < args.count, t + 1 < args.count, b + 1 < args.count
            else { return false }
            return args[m + 1] == stage.spec.model.rawValue && args[t + 1] == stage.spec.tools.map(\.rawValue).joined(separator: ",")
                && args[b + 1] == String(stage.spec.maxBudgetUSD)
        }
    }
}
