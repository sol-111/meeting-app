import Foundation

/// 会議の置き場（会議フォルダ・モデル）。アプリの置き場の決め方は知らない（呼ぶ側が渡す）
public struct MeetingPaths: Equatable, Sendable {
    /// 会議ごとのフォルダを置く場所
    public var meetings: URL
    /// 認識・話者分離のモデルを置く場所
    public var models: URL

    public init(meetings: URL, models: URL) {
        self.meetings = meetings
        self.models = models
    }
}
