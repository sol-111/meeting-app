import ClaudeCLIDomain
import ClaudeCLIKit
import Foundation
import Testing

@Suite struct DotsPortsKitTests {
    func decode(_ json: String) -> [EngineEvent] { EventDecoder.decode(Data(json.utf8)).events }

    @Test func AskUserQuestion_の承認要求は質問として読む() throws {
        let line = #"{"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","tool_use_id":"t1","input":{"questions":[{"question":"どの色？","header":"色","multiSelect":false,"options":[{"label":"赤","description":""},{"label":"青","description":""}]}]}}}"#
        let decoded = EventDecoder.decode(Data(line.utf8))
        guard case let .approvalRequested(request) = decoded.events.first else { Issue.record("読めない: \(decoded.events)"); return }
        #expect(request.questions?.first?.options.map(\.label) == ["赤", "青"])
        #expect(decoded.pendingApprovalInput?.requestID == "q1")
    }

    @Test func 答えは元の入力に_answers_を足して許可で返す() throws {
        let original = try JSONSerialization.data(withJSONObject: ["questions": [["question": "どの色？"]]])
        let data = try ControlMessages.approvalResponse(requestID: "q1", decision: .answer(["どの色？": "青"]), originalInput: original)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let response = try #require((object["response"] as? [String: Any])?["response"] as? [String: Any])
        #expect(response["behavior"] as? String == "allow")
        let updated = try #require(response["updatedInput"] as? [String: Any])
        #expect(updated["answers"] as? [String: String] == ["どの色？": "青"])
        #expect((updated["questions"] as? [[String: Any]])?.count == 1)
    }

    @Test func 使用量の知らせを読む() {
        // 2026-10-31 に本物の claude で取った rate_limit_event（抜粋）
        let line = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1793457000,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":0.6,"resetsAt":1793457000,"status":"allowed"},"seven_day":{"utilization":0.58,"resetsAt":1793534400,"status":"allowed"}}}}"#
        guard case let .planUsage(usage) = decode(line).first else { Issue.record("読めない"); return }
        #expect(usage.fiveHour == PlanUsage.Window(utilization: 0.6, resetsAt: Date(timeIntervalSince1970: 1793457000)))
        #expect(usage.sevenDay?.percent == 58)
        #expect(usage.status == "allowed")
        #expect(decode(#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}"#).isEmpty)
    }

    @Test func 裏の作業の一覧を読む() {
        let line = #"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_type":"local_bash","description":"npm run dev"},{"task_type":"local_agent","description":"調べもの"}]}"#
        #expect(decode(line) == [.backgroundTasks([BackgroundJob(kind: .shell, label: "npm run dev"), BackgroundJob(kind: .agent, label: "調べもの")])])
        #expect(decode(#"{"type":"system","subtype":"background_tasks_changed","tasks":[]}"#) == [.backgroundTasks([])])
        // サブエージェントの中の一覧は使わない
        #expect(decode(#"{"type":"system","subtype":"background_tasks_changed","parent_tool_use_id":"t9","tasks":[{"task_type":"local_bash","description":"x"}]}"#).isEmpty)
    }
}
