import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@Suite struct MeetingListGroupsTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        c.locale = Locale(identifier: "ja_JP")
        c.firstWeekday = 2
        return c
    }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func summary(_ id: String, _ at: Date) -> MeetingSummary {
        MeetingSummary(meta: MeetingMeta(id: id, setup: MeetingSetup(scene: .web), startedAt: at), hasAudio: false)
    }

    @Test func 今日昨日今週と月ごとに新しい順のまままとめる() {
        // 2026-12-10 は木曜
        let now = date(2026, 12, 10, 18)
        let meetings = [
            summary("a", date(2026, 12, 10, 14)),
            summary("b", date(2026, 12, 10, 9)),
            summary("c", date(2026, 12, 9)),
            summary("d", date(2026, 12, 7)),
            summary("e", date(2026, 12, 2)),
            summary("f", date(2026, 11, 20)),
        ]
        let groups = MeetingDisplay.groups(meetings, now: now, calendar: calendar)
        #expect(groups.map(\.label) == ["今日", "昨日", "今週", "2026年12月", "2026年11月"])
        #expect(groups.map { $0.meetings.map(\.id) } == [["a", "b"], ["c"], ["d"], ["e"], ["f"]])
    }

    @Test func 行の時刻は今日と昨日は時刻だけそれより前は日付つき() {
        let now = date(2026, 12, 10, 18)
        #expect(MeetingDisplay.rowTime(date(2026, 12, 10, 9), now: now, calendar: calendar) == "9:00")
        #expect(MeetingDisplay.rowTime(date(2026, 12, 7, 15), now: now, calendar: calendar) == "12月7日 15:00")
    }

    @Test func 札は会議のアプリで無ければ場面() {
        #expect(MeetingDisplay.appBadge(MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, app: .zoom), startedAt: Date())) == "Zoom")
        #expect(MeetingDisplay.appBadge(MeetingMeta(id: "a", setup: MeetingSetup(scene: .inPerson), startedAt: Date())) == "対面")
        #expect(MeetingDisplay.appBadge(MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date())) == "Web")
    }

    @Test func 話者の頭文字と色() {
        let remote2 = SpeakerLabel(channel: .remote, number: 2)
        #expect(MeetingDisplay.speakerInitial(remote2.name(.final), speaker: remote2) == "2")
        #expect(MeetingDisplay.speakerInitial("佐藤", speaker: remote2) == "佐")
        #expect(MeetingDisplay.speakerColorIndex(.me, count: 6) == nil)
        #expect(MeetingDisplay.speakerColorIndex(remote2, count: 6) == 2)
    }

    func lines(_ texts: [String]) -> [NumberedLine] {
        texts.enumerated().map { index, text in
            NumberedLine(number: index + 1, utterance: Utterance(speaker: SpeakerLabel(channel: .remote, number: 1), start: Double(index * 65), end: Double(index * 65 + 5), text: text))
        }
    }

    @Test func 会議の中の検索は語を全部含む行だけ() {
        let all = lines(["リリース日は1月20日", "決済のテスト", "リリースの条件は決済"])
        #expect(MeetingDisplay.matching(all, query: "").map(\.number) == [1, 2, 3])
        #expect(MeetingDisplay.matching(all, query: "リリース 決済").map(\.number) == [3])
        #expect(MeetingDisplay.matching(all, query: "ない語").isEmpty)
    }

    @Test func 全文のコピーは話者と時刻と本文() {
        let text = MeetingDisplay.plainTranscript(lines(["はい", "了解です"])) { _ in "佐藤" }
        #expect(text == "佐藤  00:00:00\nはい\n\n佐藤  00:01:05\n了解です")
    }

    @Test func 会議の窓の一行() {
        let meta = MeetingMeta(
            id: "a", setup: MeetingSetup(scene: .web, app: .zoom),
            startedAt: date(2026, 12, 6, 10), endedAt: date(2026, 12, 6, 10).addingTimeInterval(45 * 60)
        )
        #expect(MeetingDisplay.roomMeta(meta, speakers: 4, calendar: calendar) == "12月6日 10:00 · 45分 · Zoom · 話者 4人")
    }
}
