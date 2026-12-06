import Foundation

public struct DiarizationSpec: Sendable, Equatable {
    public enum Failure: Error, Equatable, Sendable {
        case unreadable(String)
    }

    public enum Key: String, CaseIterable, Sendable {
        case threshold = "thr"
        case speakers = "num"
        case minSpeakers = "min"
        case maxSpeakers = "max"
        case fa
        case fb
        case exclusive = "excl"
        case zeroVoteReembed = "zv"
        case gap
        case step
        case minSegment = "minseg"
        case excludeOverlap = "exov"
        case minSpeech = "minspeech"
        case minEmbeddingUpdate = "minupd"
        case chunkOverlap = "overlap"

        public var needsPrepare: Bool {
            switch self {
            case .step, .minSegment, .excludeOverlap: true
            default: false
            }
        }
    }

    public static let adoptedOffline = "minseg=0.5,zv=1"
    public static let defaultOffline = "default"
    public static let adoptedOnline = "online"

    public var label: String
    public var online: Bool
    public var values: [Key: Double]

    public init(_ raw: String) throws {
        label = raw
        online = false
        values = [:]
        for part in raw.split(separator: ",").map(String.init) {
            if part == Self.adoptedOnline { online = true; continue }
            if part == Self.defaultOffline { continue }
            let pair = part.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            guard pair.count == 2, let key = Key(rawValue: pair[0]), let value = Double(pair[1]), value.isFinite else {
                throw Failure.unreadable(part)
            }
            values[key] = value
        }
    }

    public var prepareKey: String {
        Key.allCases.filter(\.needsPrepare).map { "\($0.rawValue)=\(values[$0].map { String($0) } ?? "-")" }.joined(separator: ",")
    }

    public func flag(_ key: Key) -> Bool? {
        values[key].map { $0 != 0 }
    }

    public func count(_ key: Key) -> Int? {
        values[key].map { Int($0) }
    }
}
