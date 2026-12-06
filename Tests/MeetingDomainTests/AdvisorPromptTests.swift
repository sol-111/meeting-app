import Foundation
import MeetingDomain
import Testing

@Suite struct AdvisorPromptTests {
    @Test func 失敗の種類を結果の種類から分ける() {
        #expect(AdvisorFailure.from(subtype: "error_max_budget_usd") == .budget)
        #expect(AdvisorFailure.from(subtype: "error_max_turns") == .maxTurns)
        #expect(AdvisorFailure.from(subtype: "error_during_execution") == .execution)
        #expect(AdvisorFailure.from(subtype: nil) == .execution)
    }

    @Test func 読んだ記録はキーの順を固定した1行() throws {
        let line = try JSONLine.encode(AdvisorContextRecord(at: Date(timeIntervalSince1970: 0), tool: "Read", target: "a.md"))
        #expect(line == #"{"at":"1970-01-01T00:00:00Z","target":"a.md","tool":"Read"}"#)
    }
}
