import Foundation

public enum MeetingApp: String, CaseIterable, Codable, Sendable {
    case teams
    case zoom
    case webex
    case slack
    case chrome
    case edge
    case arc
    case brave
    case firefox

    public var bundlePrefixes: [String] {
        switch self {
        case .teams: ["com.microsoft.teams2", "com.microsoft.teams"]
        case .zoom: ["us.zoom.xos", "us.zoom."]
        case .webex: ["Cisco-Systems.Spark", "com.webex.", "com.cisco.webex"]
        case .slack: ["com.tinyspeck.slackmacgap"]
        case .chrome: ["com.google.Chrome"]
        case .edge: ["com.microsoft.edgemac"]
        case .arc: ["company.thebrowser."]
        case .brave: ["com.brave.Browser"]
        case .firefox: ["org.mozilla.firefox"]
        }
    }

    public var displayName: String {
        switch self {
        case .teams: "Teams"
        case .zoom: "Zoom"
        case .webex: "Webex"
        case .slack: "Slack"
        case .chrome: "Chrome"
        case .edge: "Edge"
        case .arc: "Arc・Dia"
        case .brave: "Brave"
        case .firefox: "Firefox"
        }
    }

    public var isBrowser: Bool {
        switch self {
        case .teams, .zoom, .webex, .slack: false
        case .chrome, .edge, .arc, .brave, .firefox: true
        }
    }

    public func matches(bundleID: String) -> Bool {
        bundlePrefixes.contains { prefix in
            prefix.hasSuffix(".") ? bundleID.hasPrefix(prefix) : (bundleID == prefix || bundleID.hasPrefix(prefix + "."))
        }
    }
}

public struct AudioProcess: Sendable, Equatable {
    public var objectID: UInt32
    public var pid: Int32
    public var bundleID: String
    public var isRunningOutput: Bool
    public var isRunningInput: Bool

    public init(objectID: UInt32, pid: Int32, bundleID: String, isRunningOutput: Bool, isRunningInput: Bool = false) {
        self.objectID = objectID
        self.pid = pid
        self.bundleID = bundleID
        self.isRunningOutput = isRunningOutput
        self.isRunningInput = isRunningInput
    }
}

extension MeetingApp {
    public func select(from processes: [AudioProcess]) -> [AudioProcess] {
        var seen = Set<UInt32>()
        return processes
            .filter { matches(bundleID: $0.bundleID) && seen.insert($0.objectID).inserted }
            .sorted { ($0.bundleID, $0.objectID) < ($1.bundleID, $1.objectID) }
    }
}

public enum AudioLevel {
    public static func dbfs(rms: Float) -> Float {
        guard rms > 0, rms.isFinite else { return -160 }
        return max(-160, 20 * log10f(rms))
    }

    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    public static let silenceThresholdDBFS: Float = -70
}
