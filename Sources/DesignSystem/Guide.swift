import SwiftUI

public enum GuideTopic: String, CaseIterable, Hashable, Sendable {
    case meeting, meetingTags, ask, glossary, search, speakers

    public static let meetingTopics: [GuideTopic] = allCases
}

@MainActor @Observable
public final class GuideNavigation {
    public var topic: GuideTopic

    public init(topic: GuideTopic = .meeting) {
        self.topic = topic
    }
}

public struct GuideOpener: Sendable {
    let open: @MainActor @Sendable (GuideTopic) -> Void

    public init(_ open: @escaping @MainActor @Sendable (GuideTopic) -> Void) {
        self.open = open
    }

    @MainActor public func callAsFunction(_ topic: GuideTopic) { open(topic) }
}

extension EnvironmentValues {
    @Entry public var openGuide = GuideOpener { _ in }
}

public struct GuideMenuItem: View {
    @Environment(\.openGuide) private var openGuide

    public init() {}

    public var body: some View {
        Button("使い方（⌘?）") { openGuide(.meeting) }
    }
}

public struct GuideButton: View {
    let topic: GuideTopic
    @Environment(\.openGuide) private var openGuide

    public init(_ topic: GuideTopic) {
        self.topic = topic
    }

    public var body: some View {
        Button("使い方", systemImage: "questionmark.circle") { openGuide(topic) }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("使い方を開く")
    }
}
