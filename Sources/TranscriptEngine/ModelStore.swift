import AppLogging
import CryptoKit
import Foundation
import TranscriptDomain

public struct ModelStore: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> URL

    public enum Failure: Error, Equatable, Sendable {
        case unsafePath(String)
        case hashMismatch(path: String)
        case invalidURL(String)
        case disallowedHost(String)
        case httpStatus(Int)
        case busy
    }

    public enum Status: Equatable, Sendable {
        case installed
        case unrecorded
        case missing(Int)
        case changed(Int)
        case unexpected(Int)
    }

    public static let manifestName = ".hq-model-manifest.json"
    static let lockName = ".hq-model-store.lock"
    private static let log = AppLog.logger("ModelStore")
    private static let chunkSize = 1 << 20

    public let root: URL
    private let fetch: Fetch

    public init(root: URL, fetch: @escaping Fetch = ModelStore.urlSessionFetch()) {
        self.root = root
        self.fetch = fetch
    }

    public static func urlSessionFetch(session: URLSession = .shared) -> Fetch {
        { url in
            guard ModelDownloadHost.isAllowed(url) else { throw Failure.disallowedHost(url.absoluteString) }
            let (temp, response) = try await session.download(from: url, delegate: RedirectGuard())
            do {
                try checkResponse(response)
                return temp
            } catch {
                removeIfPresent(temp)
                throw error
            }
        }
    }

    static func checkResponse(_ response: URLResponse) throws {
        if let final = response.url, !ModelDownloadHost.isAllowed(final) {
            throw Failure.disallowedHost(final.absoluteString)
        }
        guard let http = response as? HTTPURLResponse else { return }
        if (300..<400).contains(http.statusCode) {
            throw Failure.disallowedHost(http.value(forHTTPHeaderField: "Location") ?? "")
        }
        guard (200..<300).contains(http.statusCode) else { throw Failure.httpStatus(http.statusCode) }
    }

    static func allowsRedirect(to request: URLRequest) -> Bool {
        ModelDownloadHost.isAllowed(request.url)
    }

    public func directory(for model: MeetingModel) -> URL {
        directory(for: model.pin)
    }

    func directory(for pin: ModelPin) -> URL {
        root.appendingPathComponent(pin.localDirectory, isDirectory: true)
    }

    public func status(of model: MeetingModel) -> Status {
        status(of: model.pin)
    }

    func status(of pin: ModelPin) -> Status {
        let dir = directory(for: pin)
        guard let manifest = readManifest(in: dir), manifest.revision == pin.revision else { return .unrecorded }
        let recorded = Dictionary(manifest.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var missing = 0
        var changed = 0
        for file in pin.files {
            let url = dir.appendingPathComponent(file.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                missing += 1
                continue
            }
            do {
                let current = try Self.fileStamp(of: url, path: file.path)
                if current != recorded[file.path] || current.size != file.size { changed += 1 }
            } catch {
                Self.log.error("ファイルの属性を読めません: \(String(describing: type(of: error)), privacy: .public)")
                changed += 1
            }
        }
        for marker in pin.markers where Self.readMarker(dir.appendingPathComponent(marker.path)) != marker.contents {
            changed += 1
        }
        if missing > 0 { return .missing(missing) }
        if changed > 0 { return .changed(changed) }
        let extra = unexpectedFiles(in: dir, pin: pin)
        if !extra.isEmpty { return .unexpected(extra.count) }
        return .installed
    }

    public func install(_ model: MeetingModel, progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws {
        try await install(model.pin, name: model.rawValue, progress: progress)
    }

    func install(_ pin: ModelPin, name: String, progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws {
        if let unsafe = pin.unsafePaths.first { throw Failure.unsafePath(unsafe) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lock = try StoreLock(at: root.appendingPathComponent(Self.lockName))
        defer { lock.release() }

        let dir = directory(for: pin)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Self.removeIfPresent(dir.appendingPathComponent(Self.manifestName))

        for (index, file) in pin.files.enumerated() {
            try Task.checkCancellation()
            let destination = dir.appendingPathComponent(file.path)
            if FileManager.default.fileExists(atPath: destination.path), try await Self.sha256(of: destination) == file.sha256 {
                progress(index + 1, pin.files.count)
                continue
            }
            let urlString = pin.downloadURL(for: file)
            guard let url = URL(string: urlString) else { throw Failure.invalidURL(urlString) }
            let fetched = try await fetch(url)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staging = destination.deletingLastPathComponent().appendingPathComponent(".download-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: fetched, to: staging)
            } catch {
                Self.removeIfPresent(fetched)
                throw error
            }
            do {
                guard try await Self.sha256(of: staging) == file.sha256 else {
                    Self.log.error("SHA-256 が固定と違うので置きません: \(name, privacy: .public)")
                    Self.removeIfPresent(destination)
                    throw Failure.hashMismatch(path: file.path)
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
                } else {
                    try FileManager.default.moveItem(at: staging, to: destination)
                }
            } catch {
                Self.removeIfPresent(staging)
                throw error
            }
            progress(index + 1, pin.files.count)
        }
        for marker in pin.markers {
            try Data(marker.contents.utf8).write(to: dir.appendingPathComponent(marker.path), options: .atomic)
        }
        try writeManifest(for: pin, in: dir)
        Self.log.info("置きました: \(name, privacy: .public)（\(pin.files.count, privacy: .public) ファイル）")
    }

    public func verify(_ model: MeetingModel) async throws -> [String] {
        try await verify(model.pin)
    }

    func verify(_ pin: ModelPin) async throws -> [String] {
        let dir = directory(for: pin)
        var wrong: [String] = []
        for file in pin.files {
            try Task.checkCancellation()
            let url = dir.appendingPathComponent(file.path)
            if !FileManager.default.fileExists(atPath: url.path) {
                wrong.append(file.path)
            } else if try await Self.sha256(of: url) != file.sha256 {
                wrong.append(file.path)
            }
        }
        for marker in pin.markers where Self.readMarker(dir.appendingPathComponent(marker.path)) != marker.contents {
            wrong.append(marker.path)
        }
        return wrong + unexpectedFiles(in: dir, pin: pin)
    }

    struct Manifest: Codable, Equatable {
        var revision: String
        var files: [FileStamp]
    }

    struct FileStamp: Codable, Equatable {
        var path: String
        var size: Int
        var modified: TimeInterval
    }

    private func writeManifest(for pin: ModelPin, in dir: URL) throws {
        let stamps = try pin.files.map { try Self.fileStamp(of: dir.appendingPathComponent($0.path), path: $0.path) }
        let data = try JSONEncoder().encode(Manifest(revision: pin.revision, files: stamps))
        try data.write(to: dir.appendingPathComponent(Self.manifestName), options: .atomic)
    }

    private func readManifest(in dir: URL) -> Manifest? {
        let url = dir.appendingPathComponent(Self.manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        } catch {
            Self.log.error("置き場の記録を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    static func fileStamp(of url: URL, path: String) throws -> FileStamp {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? -1
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return FileStamp(path: path, size: size, modified: modified)
    }

    static func readMarker(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            log.error("印を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    func unexpectedFiles(in dir: URL, pin: ModelPin) -> [String] {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let known = pin.knownPaths.union([Self.manifestName])
        let base = dir.standardizedFileURL.path + "/"
        var extra: [String] = []
        for case let url as URL in enumerator {
            let isFile: Bool
            do {
                isFile = try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            } catch {
                Self.log.error("置き場の中を読めません: \(String(describing: type(of: error)), privacy: .public)")
                continue
            }
            guard isFile else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(base.count))
            if !known.contains(path) { extra.append(path) }
        }
        return extra.sorted()
    }

    @concurrent
    static func sha256(of url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer {
            do { try handle.close() } catch { log.error("ファイルを閉じられません: \(String(describing: type(of: error)), privacy: .public)") }
        }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func removeIfPresent(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            log.error("一時ファイルを消せません: \(String(describing: type(of: error)), privacy: .public)")
        }
    }
}

private final class StoreLock: Sendable {
    private let descriptor: Int32

    init(at url: URL) throws {
        let fd = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw ModelStore.Failure.busy
        }
        descriptor = fd
    }

    func release() {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        ModelStore.allowsRedirect(to: request) ? request : nil
    }
}
