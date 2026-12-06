import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing

@Suite struct MeetingAppWatchTests {
    struct ReadFailed: Error {}

    final class Script: Sendable {
        let steps: Mutex<[Result<[AudioProcess], ReadFailed>]>
        init(_ steps: [Result<[AudioProcess], ReadFailed>]) { self.steps = Mutex(steps) }

        func next() throws -> [AudioProcess] {
            let step = steps.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            guard let step else { return [] }
            return try step.get()
        }

        var remaining: Int { steps.withLock { $0.count } }
    }

    static func mic(_ pid: Int32, _ bundleID: String) -> AudioProcess {
        AudioProcess(objectID: UInt32(pid), pid: pid, bundleID: bundleID, isRunningOutput: false, isRunningInput: true)
    }

    @Test func 変わったときだけ知らせ読めない回は飛ばす() async {
        let teams = Self.mic(20, "com.microsoft.teams2.helper")
        let script = Script([
            .success([]),
            .success([]),
            .success([teams]),
            .failure(ReadFailed()),
            .success([teams, Self.mic(99, "com.google.Chrome.helper")]),
            .success([Self.mic(99, "com.google.Chrome.helper")]),
        ])
        let watch = MeetingAppWatch(processes: { try script.next() }, tick: {
            guard script.remaining > 0 else { throw CancellationError() }
            await Task.yield()
        }, ownPID: 99)
        var seen: [Set<MeetingApp>] = []
        for await apps in watch.activity() {
            seen.append(apps)
        }
        #expect(seen == [[], [.teams], []])
    }

    @Test func 受け手が止めたら読むのをやめる() async {
        let reads = Mutex(0)
        let watch = MeetingAppWatch(processes: {
            reads.withLock { $0 += 1 }
            return [Self.mic(20, "us.zoom.xos")]
        }, tick: { try await Task.sleep(for: .milliseconds(5)) }, ownPID: 1)
        for await apps in watch.activity() {
            #expect(apps == [.zoom])
            break
        }
        try? await Task.sleep(for: .milliseconds(50))
        let settled = reads.withLock { $0 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(reads.withLock { $0 } == settled)
    }
}
