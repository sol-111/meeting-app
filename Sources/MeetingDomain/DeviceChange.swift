import Foundation

public struct AudioShape: Equatable, Sendable {
    public var sampleRate: Double
    public var channels: UInt32

    public init(sampleRate: Double, channels: UInt32) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public func matches(_ other: AudioShape) -> Bool {
        channels == other.channels && abs(sampleRate - other.sampleRate) < 1
    }
}

public struct OpenedAudio: Equatable, Sendable {
    public var device: UInt32
    public var shape: AudioShape

    public init(device: UInt32, shape: AudioShape) {
        self.device = device
        self.shape = shape
    }
}

public enum DeviceChange {
    public enum Reaction: Equatable, Sendable {
        case keep
        case restart
        case reopen
    }

    public static func reaction(opened: OpenedAudio, now: OpenedAudio?, running: Bool) -> Reaction {
        guard let now, now.device == opened.device, now.shape.matches(opened.shape) else { return .reopen }
        return running ? .keep : .restart
    }

    public static func microphoneReaction(opened: OpenedAudio, desired: UInt32?, unitDevice: UInt32?, shape: AudioShape, running: Bool, stalled: Bool) -> Reaction {
        guard desired == opened.device, unitDevice == opened.device, shape.matches(opened.shape), !stalled else { return .reopen }
        return running ? .keep : .restart
    }

    public static let stallSeconds: Double = 4

    public static func stalled(lastDelivery: Double, now: Double) -> Bool {
        now - lastDelivery >= stallSeconds
    }

    public static func announces(switchedDevice: Bool, lossAnnounced: Bool) -> Bool {
        switchedDevice || lossAnnounced
    }
}
