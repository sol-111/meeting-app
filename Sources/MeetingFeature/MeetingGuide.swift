import DesignSystem
import Foundation

extension GuideDocument {
    /// 会議のアプリの使い方（`Resources/MeetingGuide.md`）。項目は `GuideTopic.meetingTopics`
    public static let meeting = GuideDocument.load(Bundle.meetingFeature.url(forResource: "MeetingGuide", withExtension: "md"))
}
