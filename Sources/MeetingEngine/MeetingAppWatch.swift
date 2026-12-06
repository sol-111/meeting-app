import AppLogging
import Foundation
import MeetingDomain

public struct MeetingAppWatch: Sendable {
    private static let log = AppLog.logger("MeetingAppWatch")
    public static let interval: Duration = .seconds(2)

    public var processes: @Sendable () throws -> [AudioProcess]
    public var tick: @Sendable () async throws -> Void
    public var ownPID: Int32

    public init(
        processes: @escaping @Sendable () throws -> [AudioProcess],
        tick: @escaping @Sendable () async throws -> Void,
        ownPID: Int32 = getpid()
    ) {
        self.processes = processes
        self.tick = tick
        self.ownPID = ownPID
    }

    public static func live(interval: Duration = interval) -> Self {
        Self(processes: AudioProcessList.current, tick: { try await Task.sleep(for: interval) })
    }

    public func activity() -> AsyncStream<Set<MeetingApp>> {
        AsyncStream { continuation in
            let task = Task {
                var last: Set<MeetingApp>?
                var failing = false
                while !Task.isCancelled {
                    do {
                        let now = MeetingMicrophoneUse.apps(in: try processes(), excludingPID: ownPID)
                        if failing { Self.log.info("音を扱うプロセスの一覧をまた読めました") }
                        failing = false
                        if now != last {
                            last = now
                            Self.log.info("マイクを使う会議のアプリ: \(now.map(\.rawValue).sorted().joined(separator: ","), privacy: .public)")
                            continuation.yield(now)
                        }
                    } catch {
                        if !failing { Self.log.error("音を扱うプロセスの一覧を読めません: \(String(describing: error), privacy: .public)") }
                        failing = true
                    }
                    do {
                        try await tick()
                    } catch {
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
