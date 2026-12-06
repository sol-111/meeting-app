import ClaudeCLIKit
@testable import MeetingDomain
import Testing

/// MeetingDomain は ClaudeCLIKit に依存できないので、外す環境変数の一覧を写して持っている。ずれたらここで落とす
@Suite struct AdvisorEnvironmentTests {
    @Test func 会議の段で外す親の印はボットの起動と同じ() {
        #expect(AdvisorLaunch.parentEnvironmentKeys == ClaudeLaunch.strippedEnvironmentKeys)
    }
}
