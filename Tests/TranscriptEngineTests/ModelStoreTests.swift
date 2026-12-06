import CryptoKit
import Foundation
import TranscriptDomain
@testable import TranscriptEngine
import Synchronization
import Testing

final class CallCounter: Sendable {
    private let count = Mutex(0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}

final class TempRoot: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("ModelStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        ModelStore.removeIfPresent(url)
    }
}

@Suite struct ModelStoreTests {
    let temp: TempRoot
    var root: URL { temp.url }
    let contents: [String: Data] = ["a.mlmodelc/model.mil": Data("mil".utf8), "config.json": Data("{}".utf8)]
    static let revision = String(repeating: "a", count: 40)

    init() throws {
        temp = try TempRoot()
    }

    func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    func pin(
        overriding sha256: [String: String] = [:],
        paths: [String]? = nil,
        localDirectory: String = "m/x",
        markers: [ModelMarker] = [ModelMarker(path: ".fluidaudio-revision", contents: ModelStoreTests.revision)]
    ) -> ModelPin {
        let files = (paths ?? contents.keys.sorted()).map { path in
            let data = contents[path] ?? Data()
            return ModelFile(path: path, size: data.count, sha256: sha256[path] ?? sha(data))
        }
        return ModelPin(repo: "o/r", revision: Self.revision, publishedAt: "", localDirectory: localDirectory, files: files, markers: markers)
    }

    func fetcher(calls: CallCounter) -> ModelStore.Fetch {
        let contents = contents
        return { url in
            calls.increment()
            let path = try #require(url.absoluteString.components(separatedBy: "/resolve/").last?.split(separator: "/", maxSplits: 1).last)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try (contents[String(path)] ?? Data("?".utf8)).write(to: temp)
            return temp
        }
    }

    func file(_ pin: ModelPin, _ path: String, in store: ModelStore) -> URL {
        store.directory(for: pin).appendingPathComponent(path)
    }

    func leftovers(in store: ModelStore, _ pin: ModelPin) -> [String] {
        guard let e = FileManager.default.enumerator(atPath: store.directory(for: pin).path) else { return [] }
        return e.compactMap { $0 as? String }.filter { $0.split(separator: "/").last?.hasPrefix(".download-") == true }
    }

    @Test func 固定どおりに落とし印と記録を書いてinstalledになる() async throws {
        let calls = CallCounter()
        let store = ModelStore(root: root, fetch: fetcher(calls: calls))
        let pin = pin()
        #expect(store.status(of: pin) == .unrecorded)
        try await store.install(pin, name: "t")
        #expect(store.status(of: pin) == .installed)
        #expect(try await store.verify(pin).isEmpty)
        #expect(try Data(contentsOf: file(pin, "a.mlmodelc/model.mil", in: store)) == Data("mil".utf8))
        #expect(try String(contentsOf: file(pin, ".fluidaudio-revision", in: store), encoding: .utf8) == Self.revision)
        #expect(calls.value == 2)
    }

    @Test func 置いてありSHA256が合うファイルは落とし直さない() async throws {
        let calls = CallCounter()
        let store = ModelStore(root: root, fetch: fetcher(calls: calls))
        try await store.install(pin(), name: "t")
        try await store.install(pin(), name: "t")
        #expect(calls.value == 2)
    }

    @Test func 置いてある不正なファイルは落とし直して入れ替える() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        try Data("xx".utf8).write(to: file(pin, "config.json", in: store))
        try await store.install(pin, name: "t")
        #expect(try Data(contentsOf: file(pin, "config.json", in: store)) == Data("{}".utf8))
        #expect(store.status(of: pin) == .installed)
    }

    @Test func SHA256が違えば置かず置いてあった古いものも消し一時ファイルを残さない() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let good = pin()
        try await store.install(good, name: "t")
        try Data("xx".utf8).write(to: file(good, "config.json", in: store))
        let bad = pin(overriding: ["config.json": String(repeating: "0", count: 64)])
        await #expect(throws: ModelStore.Failure.hashMismatch(path: "config.json")) {
            try await store.install(bad, name: "t")
        }
        #expect(FileManager.default.fileExists(atPath: file(bad, "config.json", in: store).path) == false)
        #expect(leftovers(in: store, bad).isEmpty)
        #expect(store.status(of: bad) == .unrecorded)
    }

    @Test func 置き場の外を指すパスは1つも落とさずに止める() async throws {
        let calls = CallCounter()
        let store = ModelStore(root: root, fetch: fetcher(calls: calls))
        await #expect(throws: ModelStore.Failure.unsafePath("../escape")) {
            try await store.install(pin(paths: ["config.json", "../escape"]), name: "t")
        }
        await #expect(throws: ModelStore.Failure.unsafePath("../out")) {
            try await store.install(pin(localDirectory: "../out"), name: "t")
        }
        await #expect(throws: ModelStore.Failure.unsafePath("../m")) {
            try await store.install(pin(markers: [ModelMarker(path: "../m", contents: "")]), name: "t")
        }
        #expect(calls.value == 0)
    }

    @Test func 置いたあとに変わったファイルはchangedになり照合でも出る() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        try Data("{ }".utf8).write(to: file(pin, "config.json", in: store))
        #expect(store.status(of: pin) == .changed(1))
        #expect(try await store.verify(pin) == ["config.json"])
    }

    @Test func 大きさが同じでも更新時刻が変わればchangedになる() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        let url = file(pin, "config.json", in: store)
        try Data("[]".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: url.path)
        #expect(store.status(of: pin) == .changed(1))
    }

    @Test func 消えたファイルはmissingになる() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        try FileManager.default.removeItem(at: file(pin, "config.json", in: store))
        #expect(store.status(of: pin) == .missing(1))
    }

    @Test func 印が違えばchangedになる() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        try Data("main".utf8).write(to: file(pin, ".fluidaudio-revision", in: store))
        #expect(store.status(of: pin) == .changed(1))
        #expect(try await store.verify(pin) == [".fluidaudio-revision"])
    }

    @Test func 固定に無いファイルはunexpectedになる() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        let pin = pin()
        try await store.install(pin, name: "t")
        try Data("x".utf8).write(to: file(pin, "requirements.txt", in: store))
        #expect(store.status(of: pin) == .unexpected(1))
        #expect(try await store.verify(pin) == ["requirements.txt"])
    }

    @Test func 別のrevisionの記録はunrecordedになる() async throws {
        let store = ModelStore(root: root, fetch: fetcher(calls: CallCounter()))
        try await store.install(pin(), name: "t")
        var other = pin()
        other.revision = String(repeating: "b", count: 40)
        #expect(store.status(of: other) == .unrecorded)
    }

    @Test func 取り消すと途中で止まり記録を書かない() async throws {
        let store = ModelStore(root: root, fetch: { _ in
            try await Task.sleep(for: .seconds(30))
            throw ModelStore.Failure.httpStatus(0)
        })
        let pin = pin()
        let task = Task { try await store.install(pin, name: "t") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(store.status(of: pin) == .unrecorded)
    }

    @Test func 同じ置き場へのinstallが走っていればbusyで止める() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (started, didStart) = AsyncStream<Void>.makeStream()
        let store = ModelStore(root: root, fetch: { _ in
            didStart.yield()
            for await _ in gate { break }
            throw ModelStore.Failure.httpStatus(0)
        })
        let first = Task { try await store.install(pin(), name: "t") }
        for await _ in started { break }
        await #expect(throws: ModelStore.Failure.busy) {
            try await store.install(pin(), name: "t")
        }
        open.yield()
        _ = await first.result
    }
}

@Suite struct ModelStoreFetchTests {
    func response(_ url: String, status: Int, location: String? = nil) throws -> HTTPURLResponse {
        let target = try #require(URL(string: url))
        return try #require(HTTPURLResponse(
            url: target,
            statusCode: status,
            httpVersion: nil,
            headerFields: location.map { ["Location": $0] }
        ))
    }

    @Test func httpsでない宛先と許していない宛先へは通信しない() async throws {
        let fetch = ModelStore.urlSessionFetch()
        for url in ["http://huggingface.co/a", "https://evil.com/a"] {
            let target = try #require(URL(string: url))
            await #expect(throws: ModelStore.Failure.disallowedHost(url)) {
                _ = try await fetch(target)
            }
        }
    }

    @Test func 転送はhttpsで許した宛先にだけ従う() throws {
        #expect(ModelStore.allowsRedirect(to: URLRequest(url: try #require(URL(string: "https://us.aws.cdn.hf.co/a")))))
        #expect(ModelStore.allowsRedirect(to: URLRequest(url: try #require(URL(string: "https://evil.com/a")))) == false)
        #expect(ModelStore.allowsRedirect(to: URLRequest(url: try #require(URL(string: "http://us.aws.cdn.hf.co/a")))) == false)
    }

    @Test func 転送を止めて返った3xxはdisallowedHostにする() throws {
        let r = try response("https://huggingface.co/o/r/resolve/x/a", status: 302, location: "https://evil.com/a")
        #expect(throws: ModelStore.Failure.disallowedHost("https://evil.com/a")) { try ModelStore.checkResponse(r) }
    }

    @Test func 最後の応答が許していない宛先ならdisallowedHostにする() throws {
        let r = try response("https://evil.com/a", status: 200)
        #expect(throws: ModelStore.Failure.disallowedHost("https://evil.com/a")) { try ModelStore.checkResponse(r) }
    }

    @Test func 成功の応答でなければhttpStatusにする() throws {
        let r = try response("https://huggingface.co/a", status: 404)
        #expect(throws: ModelStore.Failure.httpStatus(404)) { try ModelStore.checkResponse(r) }
        let ok = try response("https://us.aws.cdn.hf.co/a", status: 200)
        #expect(throws: Never.self) { try ModelStore.checkResponse(ok) }
    }
}
