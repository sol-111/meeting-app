import Foundation

public struct MeetingDetectionSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var apps: Set<MeetingApp>

    public init(enabled: Bool = true, apps: Set<MeetingApp> = Set(MeetingApp.allCases)) {
        self.enabled = enabled
        self.apps = apps
    }

    enum CodingKeys: String, CodingKey {
        case enabled, apps
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        if let names = try? c.decodeIfPresent([String].self, forKey: .apps) {
            apps = Set(names.compactMap(MeetingApp.init(rawValue:)))
        } else {
            apps = Set(MeetingApp.allCases)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(MeetingApp.allCases.filter(apps.contains).map(\.rawValue), forKey: .apps)
    }

    public func watches(_ app: MeetingApp) -> Bool {
        enabled && apps.contains(app)
    }
}

public enum MeetingMicrophoneUse {
    public static func apps(in processes: [AudioProcess], excludingPID ownPID: Int32) -> Set<MeetingApp> {
        var found = Set<MeetingApp>()
        for process in processes where process.isRunningInput && process.pid != ownPID {
            if let app = MeetingApp.allCases.first(where: { $0.matches(bundleID: process.bundleID) }) { found.insert(app) }
        }
        return found
    }
}

public enum RecordingPrompt: Equatable, Sendable {
    case ended(MeetingApp)
    case next(MeetingApp)

    public var app: MeetingApp {
        switch self {
        case let .ended(app), let .next(app): app
        }
    }
}

public struct MeetingDetection: Equatable, Sendable {
    public static let endedStopAfter: Duration = .seconds(300)

    public var settings: MeetingDetectionSettings
    public private(set) var offer: MeetingApp?
    public private(set) var active: Set<MeetingApp> = []
    public private(set) var handled: Set<MeetingApp> = []
    public private(set) var recorded: Set<MeetingApp> = []
    public private(set) var prompt: RecordingPrompt?
    public private(set) var endAnswered = false

    public init(settings: MeetingDetectionSettings = MeetingDetectionSettings()) {
        self.settings = settings
    }

    public mutating func update(active: Set<MeetingApp>, busy: Bool, recording: Bool = false) {
        let previous = self.active
        self.active = active
        if recording { watchRecording(previous: previous) }
        handled.formIntersection(active)
        if busy {
            handled.formUnion(active)
            offer = nil
            return
        }
        if let offer, !(active.contains(offer) && settings.watches(offer)) { self.offer = nil }
        guard offer == nil else { return }
        guard let next = MeetingApp.allCases.first(where: { active.contains($0) && !handled.contains($0) && settings.watches($0) }) else { return }
        offer = next
        handled.insert(next)
    }

    public mutating func settle(busy: Bool) {
        update(active: active, busy: busy)
    }

    public mutating func dismiss() {
        handled.formUnion(active)
        offer = nil
    }

    public mutating func reset(_ settings: MeetingDetectionSettings) {
        self = MeetingDetection(settings: settings)
    }

    public mutating func beginRecording() {
        recorded = active.filter(settings.watches)
        prompt = nil
        endAnswered = false
    }

    public mutating func endRecording() {
        recorded = []
        prompt = nil
        endAnswered = false
    }

    public mutating func keepRecording() {
        switch prompt {
        case .ended: endAnswered = true
        case let .next(app): recorded.insert(app)
        case nil: break
        }
        prompt = nil
    }

    private mutating func watchRecording(previous: Set<MeetingApp>) {
        let using = active.filter(settings.watches)
        guard !recorded.isEmpty else {
            recorded = using
            return
        }
        switch prompt {
        case let .next(app) where !using.contains(app): prompt = nil
        case .ended where !recorded.isDisjoint(with: using): prompt = nil
        default: break
        }
        if let arrived = MeetingApp.allCases.first(where: { using.contains($0) && !previous.contains($0) && !recorded.contains($0) }) {
            prompt = .next(arrived)
            return
        }
        guard prompt == nil, !endAnswered, recorded.isDisjoint(with: using),
              let ended = MeetingApp.allCases.first(where: recorded.contains) else { return }
        prompt = .ended(ended)
    }
}
