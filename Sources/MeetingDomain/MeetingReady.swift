import Foundation

/// 一覧の窓に出す知らせの種類（会議の後の文字起こしを作れなかった）
public enum ReadyKind: Equatable, Sendable {
    case finalizeFailed

    public var needsCare: Bool { true }
}

public struct ReadyNotice: Equatable, Sendable, Identifiable {
    public var meetingID: String
    public var kind: ReadyKind

    public var id: String { meetingID }

    public init(meetingID: String, kind: ReadyKind) {
        self.meetingID = meetingID
        self.kind = kind
    }
}

public enum ReadyNotices {
    public static let limit = 5

    public static func adding(_ notices: [ReadyNotice], _ notice: ReadyNotice, isOpen: Bool) -> [ReadyNotice] {
        let others = notices.filter { $0.meetingID != notice.meetingID }
        guard !isOpen else { return others }
        return Array(([notice] + others).prefix(limit))
    }

    public static func opened(_ notices: [ReadyNotice], _ meetingID: String) -> [ReadyNotice] {
        notices.filter { $0.meetingID != meetingID }
    }

    public static func kept(_ notices: [ReadyNotice], existing ids: Set<String>) -> [ReadyNotice] {
        notices.filter { ids.contains($0.meetingID) }
    }
}
