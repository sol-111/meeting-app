import Foundation

public struct EchoGate: Equatable, Sendable {
    public static let holdSeconds = 3.0
    public static let remoteMemorySeconds = 60.0

    struct Held: Equatable, Sendable {
        var utterance: Utterance
        var receivedAt: Double
    }

    private var held: [Held] = []
    private var remote: [Utterance] = []

    public init() {}

    public var heldCount: Int { held.count }

    public mutating func addRemote(_ utterance: Utterance) {
        remote.append(utterance)
        let horizon = utterance.end - Self.remoteMemorySeconds
        remote.removeAll { $0.end < horizon }
    }

    public mutating func addMic(_ utterance: Utterance, now: Double) {
        held.append(Held(utterance: utterance, receivedAt: now))
    }

    public struct Released: Equatable, Sendable {
        public var kept: [Utterance]
        public var dropped: Int
    }

    public mutating func release(now: Double, flush: Bool = false) -> Released {
        var kept: [Utterance] = []
        var dropped = 0
        var still: [Held] = []
        for item in held {
            guard flush || now - item.receivedAt >= Self.holdSeconds else {
                still.append(item)
                continue
            }
            if item.utterance.channel.isMicrophone, EchoFilter.isEcho(item.utterance, remote: remote) {
                dropped += 1
            } else {
                kept.append(item.utterance)
            }
        }
        held = still
        return Released(kept: kept, dropped: dropped)
    }
}

public struct TimeRange: Equatable, Sendable, Codable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }
}
