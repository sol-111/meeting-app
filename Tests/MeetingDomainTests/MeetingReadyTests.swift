import MeetingDomain
import Testing

@Suite struct MeetingReadyTests {
    @Test func 新しい知らせを前に足し同じ会議は置き換え開いている会議は知らせない() {
        var notices: [ReadyNotice] = []
        notices = ReadyNotices.adding(notices, ReadyNotice(meetingID: "a", kind: .finalizeFailed), isOpen: false)
        notices = ReadyNotices.adding(notices, ReadyNotice(meetingID: "b", kind: .finalizeFailed), isOpen: false)
        #expect(notices.map(\.meetingID) == ["b", "a"])
        notices = ReadyNotices.adding(notices, ReadyNotice(meetingID: "a", kind: .finalizeFailed), isOpen: false)
        #expect(notices == [ReadyNotice(meetingID: "a", kind: .finalizeFailed), ReadyNotice(meetingID: "b", kind: .finalizeFailed)])

        #expect(ReadyNotices.adding(notices, ReadyNotice(meetingID: "b", kind: .finalizeFailed), isOpen: true).map(\.meetingID) == ["a"])
    }

    @Test func 決まった数を超えた古い知らせは落とし開いた会議と消えた会議の知らせは下げる() {
        var notices: [ReadyNotice] = []
        for index in 0..<(ReadyNotices.limit + 2) {
            notices = ReadyNotices.adding(notices, ReadyNotice(meetingID: "m\(index)", kind: .finalizeFailed), isOpen: false)
        }
        #expect(notices.count == ReadyNotices.limit)
        #expect(notices.first?.meetingID == "m\(ReadyNotices.limit + 1)")
        #expect(ReadyNotices.opened(notices, "m6").map(\.meetingID) == ["m5", "m4", "m3", "m2"])
        #expect(ReadyNotices.kept(notices, existing: ["m3", "x"]).map(\.meetingID) == ["m3"])
    }

    @Test func 残った知らせは確定版の失敗だけで手当てが要る() throws {
        #expect(ReadyKind.finalizeFailed.needsCare)
    }
}
