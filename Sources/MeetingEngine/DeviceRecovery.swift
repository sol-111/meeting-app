import AppLogging
import CoreAudio
import Foundation
import MeetingDomain
import Synchronization

enum RebuildOutcome: Equatable, Sendable {
    case failed
    case kept
    case reopened(switchedDevice: Bool)
}

final class DeviceRecovery: Sendable {
    private static let log = AppLog.logger("DeviceRecovery")
    static let retryDelays: [Duration] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4)]

    private struct State: Sendable {
        var cancelled = false
        var running = false
        var again = false
    }

    private let state = Mutex(State())
    private let name: String
    private let rebuild: @Sendable () -> RebuildOutcome
    private let event: @Sendable (AudioSourceEvent) -> Void
    private let delays: [Duration]
    private let sleep: @Sendable (Duration) async throws -> Void

    init(
        name: String,
        delays: [Duration] = DeviceRecovery.retryDelays,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        rebuild: @escaping @Sendable () -> RebuildOutcome,
        event: @escaping @Sendable (AudioSourceEvent) -> Void
    ) {
        self.name = name
        self.delays = delays
        self.sleep = sleep
        self.rebuild = rebuild
        self.event = event
    }

    func trigger() {
        let start = state.withLock { s -> Bool in
            guard !s.cancelled else { return false }
            if s.running {
                s.again = true
                return false
            }
            s.running = true
            return true
        }
        guard start else { return }
        Task { await self.run() }
    }

    func cancel() {
        state.withLock { $0.cancelled = true }
    }

    var isCancelled: Bool { state.withLock { $0.cancelled } }

    private func run() async {
        while true {
            state.withLock { $0.again = false }
            let keepGoing = await attempt()
            let again = state.withLock { s -> Bool in
                if keepGoing, s.again, !s.cancelled { return true }
                s.running = false
                return false
            }
            if !again { return }
        }
    }

    private func attempt() async -> Bool {
        guard !isCancelled else { return false }
        if succeeded(rebuild(), lossAnnounced: false) { return true }
        Self.log.warning("\(self.name, privacy: .public) を作り直せません。間隔を空けて試し直します")
        emit(.lost)
        for delay in delays {
            do {
                try await sleep(delay)
            } catch {
                return false
            }
            guard !isCancelled else { return false }
            if succeeded(rebuild(), lossAnnounced: true) { return true }
        }
        Self.log.error("\(self.name, privacy: .public) を作り直せませんでした（試し直し \(self.delays.count, privacy: .public) 回）")
        emit(.failed)
        cancel()
        return false
    }

    private func succeeded(_ outcome: RebuildOutcome, lossAnnounced: Bool) -> Bool {
        let switchedDevice: Bool
        switch outcome {
        case .failed: return false
        case .kept: switchedDevice = false
        case let .reopened(switched): switchedDevice = switched
        }
        if DeviceChange.announces(switchedDevice: switchedDevice, lossAnnounced: lossAnnounced) {
            emit(.rebuilt)
        } else if outcome == .reopened(switchedDevice: false) {
            emit(.reopenedSameDevice)
        }
        return true
    }

    private func emit(_ value: AudioSourceEvent) {
        guard !isCancelled else { return }
        event(value)
    }
}

/// Core Audio のプロパティの変化を聞く。`remove()` で外す（外さずに捨てると聞き続ける）。
final class CoreAudioListener {
    private static let log = AppLog.logger("CoreAudioListener")
    private let object: AudioObjectID
    private let selector: AudioObjectPropertySelector
    // AudioObjectAddPropertyListenerBlock はキューを求める（外すときも同じキューを渡す）
    // swiftlint:disable:next dispatch_queue
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock
    private let added: Bool

    // swiftlint:disable:next dispatch_queue
    init?(object: AudioObjectID, selector: AudioObjectPropertySelector, queue: DispatchQueue, onChange: @escaping @Sendable () -> Void) {
        self.object = object
        self.selector = selector
        self.queue = queue
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        self.block = block
        var address = CoreAudioProperty.address(selector)
        let status = AudioObjectAddPropertyListenerBlock(object, &address, queue, block)
        guard status == noErr else {
            Self.log.error("機器の変化を聞けません: \(selector, privacy: .public) \(status, privacy: .public)")
            return nil
        }
        added = true
    }

    func remove() {
        guard added else { return }
        var address = CoreAudioProperty.address(selector)
        let status = AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
        if status != noErr { Self.log.error("機器の変化の聞き取りを外せません: \(status, privacy: .public)") }
    }
}
