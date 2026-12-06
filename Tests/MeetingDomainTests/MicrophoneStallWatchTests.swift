import Foundation
@testable import MeetingDomain
import Testing

@Suite struct MicrophoneStallWatchTests {
    @Test func 途切れたら決めた回数はすぐ開き直し知らせない() {
        var watch = MicrophoneStallWatch()
        let steps = (1...MicrophoneStallWatch.quickAttempts).map { i in
            watch.tick(now: Double(i) * DeviceChange.stallSeconds, delivered: false, stalled: true)
        }
        #expect(steps == Array(repeating: .recover, count: MicrophoneStallWatch.quickAttempts))
        #expect(watch.warned == false)
    }

    @Test func 開き直しても音が戻らなければ一度だけ知らせ間を空けて試し続ける() {
        var watch = MicrophoneStallWatch()
        var now = 0.0
        for _ in 0..<MicrophoneStallWatch.quickAttempts {
            now += DeviceChange.stallSeconds
            _ = watch.tick(now: now, delivered: false, stalled: true)
        }
        now += DeviceChange.stallSeconds
        #expect(watch.tick(now: now, delivered: false, stalled: true) == .recoverAndWarn)
        let warnedAt = now
        now += DeviceChange.stallSeconds
        #expect(watch.tick(now: now, delivered: false, stalled: true) == .wait)
        #expect(watch.tick(now: warnedAt + MicrophoneStallWatch.backoffSeconds - 0.1, delivered: false, stalled: true) == .wait)
        #expect(watch.tick(now: warnedAt + MicrophoneStallWatch.backoffSeconds, delivered: false, stalled: true) == .recover)
        #expect(watch.tick(now: warnedAt + 2 * MicrophoneStallWatch.backoffSeconds, delivered: false, stalled: true) == .recover)
        #expect(watch.warned)
    }

    @Test func 知らせたあと音が戻ったら戻ったと返し数え直す() {
        var watch = MicrophoneStallWatch()
        for i in 1...(MicrophoneStallWatch.quickAttempts + 1) {
            _ = watch.tick(now: Double(i) * DeviceChange.stallSeconds, delivered: false, stalled: true)
        }
        #expect(watch.tick(now: 100, delivered: true, stalled: false) == .resumed)
        #expect(watch == MicrophoneStallWatch())
        #expect(watch.tick(now: 101, delivered: true, stalled: false) == .wait)
    }

    @Test func 知らせる前に音が戻れば何も返さず数え直す() {
        var watch = MicrophoneStallWatch()
        for i in 1...MicrophoneStallWatch.quickAttempts {
            _ = watch.tick(now: Double(i) * DeviceChange.stallSeconds, delivered: false, stalled: true)
        }
        #expect(watch.tick(now: 20, delivered: true, stalled: false) == .wait)
        #expect(watch.tick(now: 24, delivered: false, stalled: true) == .recover)
        #expect(watch.attempts == 1)
    }

    @Test func 途切れていなければ何もしない() {
        var watch = MicrophoneStallWatch()
        #expect(watch.tick(now: 1, delivered: false, stalled: false) == .wait)
        #expect(watch == MicrophoneStallWatch())
    }
}
