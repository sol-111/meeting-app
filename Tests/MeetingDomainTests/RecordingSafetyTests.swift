import Foundation
@testable import MeetingDomain
import Testing

@Suite struct RecordingSafetyTests {
    let start = Date(timeIntervalSince1970: 1_000)

    @Test func 録った時刻は間隔ごとに1度だけ書く() {
        var checkpoint = RecordingCheckpoint(startedAt: start)
        let due = [29, 30, 31, 60].map { checkpoint.isDue(now: start.addingTimeInterval($0)) }
        #expect(due == [false, true, false, true])
    }

    @Test func ディスクの空きは悪くなったときだけ知らせ戻ったらまた知らせる() {
        var watch = DiskSpaceWatch()
        let free: [Int64] = [5_000_000_000, 900_000_000, 800_000_000, 200_000_000, 100_000_000, 2_000_000_000, 999_999_999]
        let reported = free.map { watch.check(freeBytes: $0) }
        #expect(reported == [nil, .low, nil, .critical, nil, nil, .low])
    }

    @Test func ディスクの空きの段のしきい値() {
        #expect(DiskSpaceLevel(freeBytes: DiskSpaceLevel.lowBytes) == .enough)
        #expect(DiskSpaceLevel(freeBytes: DiskSpaceLevel.lowBytes - 1) == .low)
        #expect(DiskSpaceLevel(freeBytes: DiskSpaceLevel.criticalBytes) == .low)
        #expect(DiskSpaceLevel(freeBytes: DiskSpaceLevel.criticalBytes - 1) == .critical)
        #expect(DiskSpaceLevel(freeBytes: -1) == .critical)
    }

    @Test func 主スレッドの固まりは始まりと戻りを1度ずつ知らせる() {
        var stall = MainThreadStall(now: start)
        var seen: [MainThreadStall.Event?] = []
        seen.append(stall.poll(now: start.addingTimeInterval(1)))
        seen.append(stall.responded(at: start.addingTimeInterval(1)))
        seen.append(stall.poll(now: start.addingTimeInterval(3)))
        seen.append(stall.poll(now: start.addingTimeInterval(10)))
        seen.append(stall.responded(at: start.addingTimeInterval(11)))
        seen.append(stall.responded(at: start.addingTimeInterval(12)))
        seen.append(stall.poll(now: start.addingTimeInterval(13)))
        #expect(seen == [nil, nil, .began(seconds: 2), nil, .ended(seconds: 10), nil, nil])
    }
}
