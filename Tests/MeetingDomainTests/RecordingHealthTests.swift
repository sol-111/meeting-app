import Foundation
@testable import MeetingDomain
import Testing

@Suite struct RecordingHealthTests {
    let start = Date(timeIntervalSince1970: 1_000)

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func healthy(_ seconds: TimeInterval) -> TrackCounters {
        TrackCounters(inputFrames: Int64(seconds * 48_000), inputSeconds: seconds, writtenSeconds: seconds, filledSeconds: 0)
    }

    @Test func 音が経過どおり届き文字も出ていれば緑のまま何も流さない() {
        var watch = HealthWatch(startedAt: start)
        var changes: [RecordingHealth?] = []
        for second in stride(from: 5.0, through: 60, by: 5) {
            watch.heard(.mic, voiced: true, seconds: 5)
            watch.finalized(.mic)
            changes.append(watch.evaluate(now: at(second), counters: [.mic: healthy(second), .remote: healthy(second)]))
        }
        #expect(changes.allSatisfy { $0 == nil })
        #expect(watch.current == .good)
    }

    @Test func 相手の音が三分の一しか届かず残りを無音で埋めていれば赤にする() {
        var watch = HealthWatch(startedAt: start)
        func remote(_ seconds: TimeInterval) -> TrackCounters {
            TrackCounters(inputFrames: Int64(seconds / 3 * 48_000), inputSeconds: seconds / 3, writtenSeconds: seconds, filledSeconds: seconds * 2 / 3)
        }
        _ = watch.evaluate(now: at(10), counters: [.mic: healthy(10), .remote: remote(10)])
        let health = watch.evaluate(now: at(15), counters: [.mic: healthy(15), .remote: remote(15)])
        let found = health?.issues.map { "\($0.issue.track.rawValue).\($0.issue.kind.rawValue).\($0.level)" }
        #expect(health?.level == .bad)
        #expect(found == ["remote.frameRate.bad", "remote.silenceFilled.bad"])
        #expect(watch.evaluate(now: at(20), counters: [.mic: healthy(20), .remote: remote(20)]) == nil)
    }

    @Test func 声があるのに文字にならなければ三十秒で黄六十秒で赤にし確定が出たら戻す() {
        var watch = HealthWatch(startedAt: start)
        var levels: [HealthLevel?] = []
        for second in stride(from: 5.0, through: 60, by: 5) {
            watch.heard(.remote, voiced: true, seconds: 5)
            levels.append(watch.evaluate(now: at(second), counters: [.remote: healthy(second)])?.level)
        }
        #expect(levels == [nil, nil, nil, nil, nil, .caution, nil, nil, nil, nil, nil, .bad])
        watch.finalized(.remote)
        #expect(watch.evaluate(now: at(65), counters: [.remote: healthy(65)])?.level == .good)
    }

    @Test func 黙っている間は文字が出なくても黄にしない() {
        var watch = HealthWatch(startedAt: start)
        for second in stride(from: 5.0, through: 120, by: 5) {
            watch.heard(.remote, voiced: false, seconds: 5)
            #expect(watch.evaluate(now: at(second), counters: [.remote: healthy(second)]) == nil)
        }
    }

    @Test func 始めと機器の作り直しの直後は届く量と遅れを見ない() {
        var watch = HealthWatch(startedAt: start)
        let nothing = TrackCounters()
        #expect(watch.evaluate(now: at(5), counters: [.mic: nothing]) == nil)
        watch.deviceChanged(.mic, at: at(20))
        _ = watch.evaluate(now: at(15), counters: [.mic: healthy(15)])
        #expect(watch.current == .good)
        #expect(watch.evaluate(now: at(25), counters: [.mic: healthy(15)]) == nil)
        let behind = watch.evaluate(now: at(35), counters: [.mic: healthy(15)])
        #expect(behind?.level == .bad)
        #expect(behind?.issues.map(\.issue.kind) == [.frameRate, .fileBehind])
    }

    @Test func 録音ファイルの遅れは五秒で黄十五秒で赤() {
        var watch = HealthWatch(startedAt: start)
        _ = watch.evaluate(now: at(10), counters: [.mic: healthy(10)])
        let counters = TrackCounters(inputSeconds: 15, writtenSeconds: 14)
        #expect(watch.evaluate(now: at(15), counters: [.mic: counters]) == nil)
        let late = TrackCounters(inputSeconds: 20, writtenSeconds: 14)
        let health = watch.evaluate(now: at(20), counters: [.mic: late])
        #expect(health?.issues.first?.issue == .fileBehind(.mic, seconds: 6))
        #expect(health?.level == .caution)
    }

    @Test func 間隔が来るまで見ない() {
        let watch = HealthWatch(startedAt: start)
        #expect(watch.isDue(now: at(HealthWatch.interval - 0.1)) == false)
        #expect(watch.isDue(now: at(HealthWatch.interval)))
    }
}
