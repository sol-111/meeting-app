import DesignSystem
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing

@Suite struct ListDisplayTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return calendar
    }

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    @Test func 日付は今日と昨日を言葉にし同じ年は月日だけ前の年は年から出す() {
        let now = date(2026, 12, 3, 15, 0)
        #expect(MeetingDisplay.listDate(date(2026, 12, 3, 10, 30), now: now, calendar: calendar) == "\(MeetingText.dateToday.text) 10:30")
        #expect(MeetingDisplay.listDate(date(2026, 12, 2, 9, 5), now: now, calendar: calendar) == "\(MeetingText.dateYesterday.text) 9:05")
        #expect(MeetingDisplay.listDate(date(2026, 11, 28, 9, 30), now: now, calendar: calendar) == "11/28 9:30")
        #expect(MeetingDisplay.listDate(date(2025, 1, 15, 17, 0), now: now, calendar: calendar) == "2025/1/15")
    }

    @Test func 長さは終わった会議だけ分で出し1時間を超えたら時間を足す() {
        let start = date(2026, 12, 3, 10, 0)
        var meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start)
        #expect(MeetingDisplay.duration(meta) == nil)
        meta.endedAt = start.addingTimeInterval(48 * 60 + 20)
        #expect(MeetingDisplay.duration(meta) == "48\(MeetingText.durationMinutes.text)")
        meta.endedAt = start.addingTimeInterval(62 * 60)
        #expect(MeetingDisplay.duration(meta) == "1\(MeetingText.durationHours.text)2\(MeetingText.durationMinutes.text)")
    }

    @Test func 一覧の2行目は日時と長さと場面とタグをつなぐ() {
        let now = date(2026, 12, 3, 15, 0)
        var meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, tags: ["案件B"]), startedAt: date(2026, 12, 3, 10, 30))
        let scene = MeetingMessages.scene(.web).text
        #expect(MeetingDisplay.caption(meta, now: now, calendar: calendar) == "\(MeetingText.dateToday.text) 10:30・\(scene)・案件B")
        meta.endedAt = meta.startedAt.addingTimeInterval(30 * 60)
        #expect(MeetingDisplay.caption(meta, now: now, calendar: calendar) == "\(MeetingText.dateToday.text) 10:30・30\(MeetingText.durationMinutes.text)・\(scene)・案件B")
    }

    @Test func 窓の題は一覧に無ければ録音中の会議から出しどちらにも無ければidを出す() {
        let start = date(2026, 12, 3, 10, 0)
        var state = MeetingFeature.State()
        #expect(state.recordingStartedAt == nil)
        state.phase = .recording(MeetingMeta(id: "r", setup: MeetingSetup(scene: .web), startedAt: start, title: "録音中の会議"))
        #expect(state.recordingStartedAt == start)
        #expect(MeetingDisplay.title("r", meetings: [], recording: state.recordingMeta) == "録音中の会議")
        #expect(MeetingDisplay.title("x", meetings: [], recording: state.recordingMeta) == "x")
        #expect(MeetingFeature.WindowID(meetingID: "r").meetingID == "r")
    }

}
