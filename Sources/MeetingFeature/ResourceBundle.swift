import Foundation

extension Bundle {
    /// MeetingFeature の資源（訳の表・使い方の本文）を持つ bundle。
    /// SwiftPM が作る `Bundle.module` は `Meeting.app/` の直下とビルドの場所（.build）しか見ないので、
    /// `make meeting-app` が置く `Contents/Resources/` を先に探す。無ければ `Bundle.module`（テストと swift run）
    static let meetingFeature: Bundle = {
        if let resources = Bundle.main.resourceURL,
           let bundle = Bundle(url: resources.appendingPathComponent("BakupuMeeting_MeetingFeature.bundle"))
        {
            return bundle
        }
        return .module
    }()
}
