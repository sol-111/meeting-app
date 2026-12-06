import Foundation

public enum MeetingModel: String, CaseIterable, Sendable {
    case diarizerOffline
    case diarizerOnline
    case vad
    case localVqe
    case parakeetJa
    case whisperTurbo
    case whisperTokenizer
}

public struct ModelPin: Sendable, Equatable {
    public var repo: String
    public var revision: String
    public var publishedAt: String
    public var localDirectory: String
    public var files: [ModelFile]
    public var markers: [ModelMarker]

    public init(
        repo: String,
        revision: String,
        publishedAt: String,
        localDirectory: String,
        files: [ModelFile],
        markers: [ModelMarker] = []
    ) {
        self.repo = repo
        self.revision = revision
        self.publishedAt = publishedAt
        self.localDirectory = localDirectory
        self.files = files
        self.markers = markers
    }

    public var totalSize: Int { files.reduce(0) { $0 + $1.size } }

    public var hasSafeLocalDirectory: Bool { ModelPath.isSafe(localDirectory) }

    public var unsafePaths: [String] {
        var bad = files.map(\.path).filter { !ModelPath.isSafe($0) } + markers.map(\.path).filter { !ModelPath.isSafe($0) }
        if !hasSafeLocalDirectory { bad.insert(localDirectory, at: 0) }
        return bad
    }

    public var knownPaths: Set<String> { Set(files.map(\.path) + markers.map(\.path)) }

    public var publishedDate: Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: publishedAt) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: publishedAt)
    }
}

public struct ModelFile: Sendable, Equatable {
    public var path: String
    public var size: Int
    public var sha256: String

    public init(path: String, size: Int, sha256: String) {
        self.path = path
        self.size = size
        self.sha256 = sha256
    }

    public var hasSafePath: Bool { ModelPath.isSafe(path) }
}

public struct ModelMarker: Sendable, Equatable {
    public var path: String
    public var contents: String

    public init(path: String, contents: String) {
        self.path = path
        self.contents = contents
    }
}

public enum ModelPath {
    public static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public static func percentEncoded(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? String($0) }
            .joined(separator: "/")
    }
}

extension ModelPin {
    public func downloadURL(for file: ModelFile, endpoint: String = "https://huggingface.co") -> String {
        "\(endpoint)/\(repo)/resolve/\(revision)/\(ModelPath.percentEncoded(file.path))"
    }
}

public enum ModelDownloadHost {
    public static func isAllowed(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https" else { return false }
        return isAllowedHost(url.host())
    }

    public static func isAllowedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return host == "huggingface.co" || host == "hf.co" || host.hasSuffix(".hf.co")
    }
}
