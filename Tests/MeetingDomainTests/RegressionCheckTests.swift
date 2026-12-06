import Foundation
@testable import MeetingDomain
import Testing

@Suite struct RegressionCheckTests {
    func health(_ level: HealthLevel, _ issues: [RecordingHealth.Finding] = []) -> RecordingHealth {
        RecordingHealth(level: level, issues: issues)
    }

    @Test func 見張りのいちばん悪い印と理由を重ねずに集める() {
        var tally = RegressionCheck.Tally()
        tally.record(.good)
        tally.record(health(.caution, [.init(.frameRate(.remote, ratio: 0.8), .caution)]))
        tally.record(health(.caution, [.init(.frameRate(.remote, ratio: 0.82), .caution)]))
        tally.record(.good)
        tally.finalized(.mic)
        tally.finalized(.mic)
        #expect(tally.worst == .caution)
        #expect(tally.reasons == ["remote.frameRate"])
        #expect(tally.finals == [.mic: 2])
    }

    @Test func 赤は不合格で黄は注意で長時間は相手の文字と二の速さも見る() {
        var tally = RegressionCheck.Tally()
        #expect(RegressionCheck.judge(tally, condition: .builtIn) == .pass)
        #expect(RegressionCheck.judge(tally, condition: .soak) == .fail)
        tally.finalized(.remote)
        #expect(RegressionCheck.judge(tally, condition: .soak, finalizeRatio: 0.06) == .pass)
        #expect(RegressionCheck.judge(tally, condition: .soak, finalizeRatio: 0.5) == .fail)
        #expect(RegressionCheck.judge(tally, condition: .soak, finalizeRatio: .infinity) == .fail)
        tally.record(health(.caution, [.init(.fileBehind(.mic, seconds: 6), .caution)]))
        #expect(RegressionCheck.judge(tally, condition: .headsetHFP) == .warn)
        tally.record(health(.bad, [.init(.silenceFilled(.remote, ratio: 0.7), .bad)]))
        #expect(RegressionCheck.judge(tally, condition: .headsetHFP) == .fail)
    }

    @Test func 表は条件ごとに最新の結果を出し回していない条件は未にする() throws {
        let old = RegressionRun(condition: .builtIn, at: Date(timeIntervalSince1970: 10), seconds: 60, worst: .bad, reasons: [], finals: [:], verdict: .fail)
        let new = RegressionRun(condition: .builtIn, at: Date(timeIntervalSince1970: 20), seconds: 60, worst: .good, reasons: [], finals: [.mic: 3], verdict: .pass)
        let text = try [old, new].map(RegressionCheck.line).joined(separator: "\n") + "\n壊れた行\n\n"
        let parsed = RegressionCheck.parse(text)
        #expect(parsed.runs == [old, new])
        #expect(parsed.skipped == 1)
        let rows = RegressionCheck.report(parsed.runs)
        #expect(rows.map(\.condition) == RegressionCondition.allCases)
        #expect(rows.first?.verdict == .pass)
        #expect(rows.dropFirst().allSatisfy { $0.verdict == .missing })
        #expect(RegressionCheck.overall(rows) == .missing)
        #expect(RegressionCheck.overall(RegressionCondition.allCases.map { RegressionCheck.Row(condition: $0, verdict: .pass, run: nil) }) == .pass)
        #expect(RegressionCheck.overall([RegressionCheck.Row(condition: .soak, verdict: .fail, run: nil)]) == .fail)
    }
}
