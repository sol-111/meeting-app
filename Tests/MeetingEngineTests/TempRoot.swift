import Foundation
import MeetingEngine
import Synchronization
import TranscriptEngine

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

    var trash: URL { url.appending(path: "Trash", directoryHint: .isDirectory) }

    func meetingStore() -> MeetingStore {
        let trash = trash
        return MeetingStore(root: url.appending(path: "Meetings")) { item in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            var target = trash.appending(path: item.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) { target = trash.appending(path: "\(UUID().uuidString) \(item.lastPathComponent)") }
            try FileManager.default.moveItem(at: item, to: target)
        }
    }

    deinit {
        ModelStore.removeIfPresent(url)
    }
}
