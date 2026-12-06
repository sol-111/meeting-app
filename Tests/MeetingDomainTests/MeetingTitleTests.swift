import Foundation
@testable import MeetingDomain
import Testing
import TranscriptDomain

@Suite struct MeetingTitleTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .current

    func meta(title: String? = nil, importedFrom: String? = nil) -> MeetingMeta {
        MeetingMeta(id: "2027-01-15_170000", setup: MeetingSetup(scene: .web), startedAt: start, importedFrom: importedFrom, title: title)
    }

    @Test func 空白と改行は詰め空なら持たず長すぎる名前は切る() {
        #expect(MeetingTitle.normalize(nil) == nil)
        #expect(MeetingTitle.normalize("  \n ") == nil)
        #expect(MeetingTitle.normalize(" 定例\n第 3 回 ") == "定例 第 3 回")
        #expect(MeetingTitle.normalize(String(repeating: "あ", count: 200))?.count == MeetingTitle.maxLength)
        #expect(meta(title: "  ").title == nil)
    }

    @Test func 出し方は付けた名前_議事録の題_取り込んだファイル_日時の順() {
        #expect(MeetingTitle.display(meta(title: "A 社定例", importedFrom: "rec.m4a"), minutesTitle: "予算", timeZone: tokyo) == "A 社定例")
        #expect(MeetingTitle.display(meta(importedFrom: "rec.m4a"), minutesTitle: "予算", timeZone: tokyo) == "予算")
        #expect(MeetingTitle.display(meta(importedFrom: "rec.m4a"), minutesTitle: " ", timeZone: tokyo) == "rec.m4a")
        #expect(MeetingTitle.display(meta(), minutesTitle: nil, timeZone: tokyo) == "2027-01-15 17:00")
        #expect(MeetingSummary(meta: meta(), hasAudio: false, minutesTitle: "予算").displayTitle(timeZone: tokyo) == "予算")
    }

    @Test func 名前の無い古いmeeting_jsonを読み名前は書いたときだけ残す() throws {
        let old = """
        {"id":"2027-01-15_170000","setup":{"scene":"web","tags":[],"advisorEnabled":false},"startedAt":"2027-01-15T08:00:00Z","finalize":{"done":{}}}
        """
        let decoded = try MeetingMeta.decode(Data(old.utf8))
        #expect(decoded.title == nil)
        let plain = try #require(String(data: try MeetingMeta.encode(decoded), encoding: .utf8))
        #expect(plain.contains("\"title\"") == false)
        var named = decoded
        named.title = "A 社定例"
        let again = try MeetingMeta.decode(try MeetingMeta.encode(named))
        #expect(again.title == "A 社定例")
        #expect(again == named)
    }

    @Test func 横断の検索は会議名にも当たり当たりの題は会議名を出す() {
        let doc = MeetingSearch.Indexed(MeetingSearchDocument(
            meetingID: "a", startedAt: start, tags: [],
            lines: [NumberedLine(number: 1, utterance: Utterance(id: UUID(), speaker: .me, start: 0, end: 1, text: "始めます"))],
            meetingTitle: "A 社定例"
        ))
        let hits = MeetingSearch.search(MeetingSearchQuery(text: "定例"), in: [doc], glossary: Glossary(), now: start)
        #expect(hits.map(\.meetingID) == ["a"])
        #expect(hits.first?.title == "A 社定例")
        #expect(hits.first?.snippets.first?.line == nil)
    }
}
