public enum MeetingLanguage: String, Codable, CaseIterable, Sendable {
    case japanese = "ja"
    case english = "en"

    public var speechLocaleIdentifier: String {
        switch self {
        case .japanese: "ja_JP"
        case .english: "en_US"
        }
    }

    public var code: String { rawValue }
}
