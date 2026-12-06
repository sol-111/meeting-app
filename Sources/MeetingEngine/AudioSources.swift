import AppLogging
@preconcurrency import AVFAudio
import CoreAudio
import Foundation
import MeetingDomain
import Synchronization

public protocol AudioSource: AnyObject, Sendable {
    /// 始める。`deliver` は音の処理のスレッドから呼ぶ（バッファは呼び出しの間だけ有効。中で写す）
    func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer, _ hostTime: UInt64) -> Void,
        event: @escaping @Sendable (AudioSourceEvent) -> Void
    ) async throws(StartFailure)
    func stop()
}

public enum AudioSourceEvent: Equatable, Sendable {
    case rebuilt
    case reopenedSameDevice
    case lost
    case failed
    case silent
    case resumed
    case microphone(MicrophoneStatus)
}

public enum HostClock {
    public static func seconds(_ hostTime: UInt64) -> Double {
        AVAudioTime.seconds(forHostTime: hostTime)
    }

    public static func now() -> UInt64 {
        mach_absolute_time()
    }
}

public final class MicrophoneSource: AudioSource {
    private static let log = AppLog.logger("MicrophoneSource")
    struct Opened: Equatable {
        var device: AudioObjectID
        var pinned: Bool
    }

    struct State: ~Copyable {
        var input: DeviceInput?
        var opened: Opened?
        var deviceListeners: [CoreAudioListener] = []
        var listeners: [CoreAudioListener] = []
        var outputRateListener: CoreAudioListener?
        var recovery: DeviceRecovery?
        var deliver: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?
        var event: (@Sendable (AudioSourceEvent) -> Void)?
        var reported: MicrophoneStatus?
        var stallWatch: Task<Void, Never>?
        var stall = MicrophoneStallWatch()
        var stopped = false
    }

    private let choice: MicrophoneChoice
    private let state = Mutex(State())
    private let lastDelivery = DeliveryClock()
    // AVAudioEngine の作り直しの知らせを受ける直列の口（OS の通知の口がキューを求める）
    // swiftlint:disable:next dispatch_queue
    private let queue = DispatchQueue(label: EngineNames.queue("microphone"))

    public init(choice: MicrophoneChoice = .auto) {
        self.choice = choice
    }

    public func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void,
        event: @escaping @Sendable (AudioSourceEvent) -> Void
    ) async throws(StartFailure) {
        guard await AVAudioApplication.requestRecordPermission() else { throw .microphoneDenied }
        let lastDelivery = self.lastDelivery
        let deliver: @Sendable (AVAudioPCMBuffer, UInt64) -> Void = { buffer, hostTime in
            lastDelivery.delivered()
            deliver(buffer, hostTime)
        }
        var made: (Opened, DeviceInput)?
        for delay in Self.startRetryDelays {
            let opened = try Self.resolve(choice)
            if let input = Self.open(opened, deliver: deliver) {
                made = (opened, input)
                break
            }
            try? await Task.sleep(for: delay)
        }
        guard let (opened, input) = made else { throw .microphoneUnavailable }
        let recovery = DeviceRecovery(name: "マイク", rebuild: { [weak self] in self?.rebuild() ?? .failed }, event: event)
        let queue = self.queue
        let system = AudioObjectID(kAudioObjectSystemObject)
        lastDelivery.mark()
        state.withLock { s in
            s.stallWatch = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: Self.stallCheckInterval)
                    } catch {
                        return
                    }
                    guard let self else { return }
                    self.checkStall()
                }
            }
            s.input = input
            s.opened = opened
            s.deliver = deliver
            s.event = event
            s.recovery = recovery
            s.deviceListeners = Self.listen(input.device, queue: queue, recovery: recovery)
            s.listeners = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices].compactMap { selector in
                CoreAudioListener(object: system, selector: selector, queue: queue) { [weak self] in self?.reconsider() }
            }
            if let output = CoreAudioListener(object: system, selector: kAudioHardwarePropertyDefaultOutputDevice, queue: queue, onChange: { [weak self] in self?.outputChanged() }) {
                s.listeners.append(output)
            }
            s.outputRateListener = Self.listenOutputRate(queue: queue) { [weak self] in self?.outputRateChanged() }
            report(&s)
        }
        Self.log.info("マイクを開きました（内蔵に固定 \(opened.pinned, privacy: .public)）")
    }

    public func stop() {
        let (input, listeners, recovery) = state.withLock { s -> (DeviceInput?, [CoreAudioListener], DeviceRecovery?) in
            let listeners = s.listeners + s.deviceListeners + [s.outputRateListener].compactMap(\.self)
            s.stallWatch?.cancel()
            defer {
                s.stallWatch = nil
                s.input = nil
                s.opened = nil
                s.deviceListeners = []
                s.listeners = []
                s.outputRateListener = nil
                s.recovery = nil
                s.deliver = nil
                s.event = nil
                s.stopped = true
            }
            return (s.input, listeners, s.recovery)
        }
        recovery?.cancel()
        for listener in listeners { listener.remove() }
        input?.stop()
    }

    static let startRetryDelays: [Duration] = [.milliseconds(200), .milliseconds(500), .zero]

    static func resolve(_ choice: MicrophoneChoice) throws(StartFailure) -> Opened {
        try resolve(choice, builtIn: AudioDevices.builtInInput(), defaultInput: AudioDevices.defaultInput(), transport: AudioDevices.transport)
    }

    static func resolve(
        _ choice: MicrophoneChoice, builtIn: AudioObjectID?, defaultInput: AudioObjectID?, transport: (AudioObjectID) -> AudioTransport?
    ) throws(StartFailure) -> Opened {
        let target = MicrophoneSelection.target(choice: choice, defaultInput: defaultInput.flatMap(transport), builtInAvailable: builtIn != nil)
        switch target {
        case .builtIn:
            guard let builtIn else { throw .microphoneUnavailable }
            return Opened(device: builtIn, pinned: true)
        case .systemDefault:
            guard let defaultInput else { throw .microphoneUnavailable }
            return Opened(device: defaultInput, pinned: false)
        case .bluetoothOnly:
            log.warning("既定の入力が Bluetooth か種類の分からない機器で内蔵マイクが無いので、マイクを開きません")
            throw .microphoneBluetoothOnly
        }
    }

    private static func resolveOrNil(_ choice: MicrophoneChoice) -> Opened? {
        do {
            return try resolve(choice)
        } catch {
            log.warning("開くマイクが決まりません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    static func keeps(_ opened: Opened?, desired: Opened?) -> Bool {
        guard let opened, let desired else { return false }
        return opened.device == desired.device
    }

    private func reconsider() {
        let desired = Self.resolveOrNil(choice)
        let recovery = state.withLock { s -> DeviceRecovery? in
            guard !s.stopped else { return nil }
            if let desired, Self.keeps(s.opened, desired: desired) {
                s.opened = desired
                report(&s)
                return nil
            }
            return s.recovery
        }
        recovery?.trigger()
    }

    private func outputChanged() {
        let queue = self.queue
        state.withLock { s in
            guard !s.stopped else { return }
            s.outputRateListener?.remove()
            s.outputRateListener = Self.listenOutputRate(queue: queue) { [weak self] in self?.outputRateChanged() }
            report(&s)
        }
    }

    private func outputRateChanged() {
        state.withLock { s in
            guard !s.stopped else { return }
            report(&s)
        }
    }

    // Core Audio のプロパティの知らせはキューを求める
    // swiftlint:disable:next dispatch_queue
    private static func listenOutputRate(queue: DispatchQueue, onChange: @escaping @Sendable () -> Void) -> CoreAudioListener? {
        guard let output = AudioDevices.defaultOutput() else { return nil }
        return CoreAudioListener(object: output, selector: kAudioDevicePropertyNominalSampleRate, queue: queue, onChange: onChange)
    }

    private func report(_ s: inout State) {
        guard let opened = s.opened, let event = s.event else { return }
        let status = MicrophoneStatus(
            name: AudioDevices.name(opened.device),
            transport: AudioDevices.transport(opened.device) ?? .other,
            pinned: opened.pinned,
            headsetHFP: AudioDevices.outputLooksHFP()
        )
        guard status != s.reported else { return }
        s.reported = status
        event(.microphone(status))
    }

    static let stallCheckInterval: Duration = .seconds(1)

    private func isStalled() -> Bool {
        DeviceChange.stalled(lastDelivery: lastDelivery.seconds, now: HostClock.seconds(HostClock.now()))
    }

    private func checkStall() {
        let stalled = isStalled()
        let now = HostClock.seconds(HostClock.now())
        let lastDelivery = self.lastDelivery
        let (step, recovery, event) = state.withLock { s -> (MicrophoneStallWatch.Step, DeviceRecovery?, (@Sendable (AudioSourceEvent) -> Void)?) in
            guard !s.stopped, s.input != nil, let recovery = s.recovery, !recovery.isCancelled else { return (.wait, nil, nil) }
            let step = s.stall.tick(now: now, delivered: lastDelivery.takeDelivered(), stalled: stalled)
            return (step, recovery, s.event)
        }
        switch step {
        case .wait:
            return
        case .resumed:
            Self.log.info("マイクの音がまた届きました")
            event?(.resumed)
        case .recover:
            Self.log.warning("マイクの音が \(DeviceChange.stallSeconds, privacy: .public) 秒届いていないので、確かめ直します")
            recovery?.trigger()
        case .recoverAndWarn:
            Self.log.error("マイクを \(MicrophoneStallWatch.quickAttempts, privacy: .public) 回開き直しても音が届かないので知らせ、\(MicrophoneStallWatch.backoffSeconds, privacy: .public) 秒ごとに試し直します")
            event?(.silent)
            recovery?.trigger()
        }
    }

    private func rebuild() -> RebuildOutcome {
        let desired = Self.resolveOrNil(choice)
        let queue = self.queue
        let stalled = isStalled()
        let lastDelivery = self.lastDelivery
        let outcome = state.withLock { s -> RebuildOutcome in
            guard !s.stopped, let deliver = s.deliver, let recovery = s.recovery else { return .failed }
            if let input = s.input, let opened = s.opened {
                switch Self.reaction(input, opened: opened, desired: desired, stalled: stalled) {
                case .keep:
                    return .kept
                case .restart:
                    if Self.restart(input) {
                        lastDelivery.mark()
                        return .kept
                    }
                case .reopen:
                    break
                }
            }
            for listener in s.deviceListeners { listener.remove() }
            s.deviceListeners = []
            s.input?.stop()
            s.input = nil
            guard let desired, let input = Self.open(desired, deliver: deliver) else { return .failed }
            lastDelivery.mark()
            let switchedDevice = s.opened?.device != desired.device
            s.input = input
            s.opened = desired
            s.deviceListeners = Self.listen(input.device, queue: queue, recovery: recovery)
            report(&s)
            return .reopened(switchedDevice: switchedDevice)
        }
        Self.log.info("入力の機器か形式の知らせを受けました（\(String(describing: outcome), privacy: .public)・音が途切れていた \(stalled, privacy: .public)）")
        return outcome
    }

    private static func reaction(_ input: DeviceInput, opened: Opened, desired: Opened?, stalled: Bool) -> DeviceChange.Reaction {
        DeviceChange.microphoneReaction(
            opened: OpenedAudio(device: opened.device, shape: input.shape),
            desired: desired?.device,
            unitDevice: input.currentDevice,
            shape: input.currentShape() ?? AudioShape(sampleRate: 0, channels: 0),
            running: input.isRunning,
            stalled: stalled
        )
    }

    private static func restart(_ input: DeviceInput) -> Bool {
        do {
            try input.start()
            log.info("止まったマイクを同じ機器のまま動かし直しました")
            return true
        } catch {
            log.error("止まったマイクを動かし直せません: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // Core Audio のプロパティの知らせはキューを求める
    // swiftlint:disable:next dispatch_queue
    private static func listen(_ device: AudioObjectID, queue: DispatchQueue, recovery: DeviceRecovery) -> [CoreAudioListener] {
        [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive].compactMap { selector in
            CoreAudioListener(object: device, selector: selector, queue: queue) { recovery.trigger() }
        }
    }

    private static func open(_ opened: Opened, deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) -> DeviceInput? {
        do {
            let input = try DeviceInput(device: opened.device, deliver: deliver)
            log.info("マイクの機器を開きました（\(input.shape.sampleRate, privacy: .public) Hz・\(input.shape.channels, privacy: .public) ch）")
            return input
        } catch {
            log.warning("マイクを開けません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

final class DeliveryClock: Sendable {
    private let hostTime = Atomic<UInt64>(0)
    private let deliveredSinceTake = Atomic<Bool>(false)

    func mark() {
        hostTime.store(HostClock.now(), ordering: .relaxed)
    }

    func delivered() {
        mark()
        deliveredSinceTake.store(true, ordering: .relaxed)
    }

    func takeDelivered() -> Bool {
        deliveredSinceTake.exchange(false, ordering: .relaxed)
    }

    var seconds: Double {
        HostClock.seconds(hostTime.load(ordering: .relaxed))
    }
}

/// 集約デバイスは作った時点の出力機器に結び付く（docs/decisions/2026-11-11_meeting-advisor.md「機器の切り替え」）
public final class RemoteTapSource: AudioSource {
    private static let log = AppLog.logger("RemoteTapSource")

    struct State: ~Copyable {
        var capture: ProcessTapCapture?
        var openedOutput: AudioObjectID?
        var outputListener: CoreAudioListener?
        var formatListener: CoreAudioListener?
        var recovery: DeviceRecovery?
        var deliver: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?
        var stopped = false
    }

    private let target: TapTarget
    private let state = Mutex(State())
    // Core Audio のプロパティの知らせ（AudioObjectAddPropertyListenerBlock）はキューを求める
    // swiftlint:disable:next dispatch_queue
    private let queue = DispatchQueue(label: EngineNames.queue("remote-tap"))

    public init(target: TapTarget) {
        self.target = target
    }

    public func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void,
        event: @escaping @Sendable (AudioSourceEvent) -> Void
    ) async throws(StartFailure) {
        let recovery = DeviceRecovery(name: "相手の音", rebuild: { [weak self] in self?.rebuild() ?? .failed }, event: event)
        let target = self.target
        let queue = self.queue
        do {
            try state.withLock { s throws in
                let capture = try ProcessTapCapture(target: target, recordTo: nil, onSecond: { _ in }, onBuffer: deliver)
                s.capture = capture
                s.openedOutput = capture.outputDevice
                s.deliver = deliver
                s.recovery = recovery
                s.formatListener = Self.listenFormat(of: capture, queue: queue, recovery: recovery)
                s.outputListener = CoreAudioListener(object: AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyDefaultOutputDevice, queue: queue) {
                    recovery.trigger()
                }
            }
        } catch {
            Self.log.error("tap を作れません: \(String(describing: type(of: error)), privacy: .public)・code \((error as NSError).code, privacy: .public)")
            throw .microphoneUnavailable
        }
    }

    public func stop() {
        let (capture, output, format, recovery) = state.withLock { s -> (ProcessTapCapture?, CoreAudioListener?, CoreAudioListener?, DeviceRecovery?) in
            defer {
                s.capture = nil
                s.outputListener = nil
                s.formatListener = nil
                s.recovery = nil
                s.deliver = nil
                s.stopped = true
            }
            return (s.capture, s.outputListener, s.formatListener, s.recovery)
        }
        recovery?.cancel()
        output?.remove()
        format?.remove()
        capture?.stop()
    }

    private func rebuild() -> RebuildOutcome {
        let target = self.target
        let queue = self.queue
        let output = AudioDevices.defaultOutput()
        let outcome = state.withLock { s -> RebuildOutcome in
            guard !s.stopped, let deliver = s.deliver, let recovery = s.recovery else { return .failed }
            if let capture = s.capture, Self.continues(capture, output: output) { return .kept }
            s.formatListener?.remove()
            s.formatListener = nil
            s.capture?.stop()
            s.capture = nil
            do {
                let capture = try ProcessTapCapture(target: target, recordTo: nil, onSecond: { _ in }, onBuffer: deliver)
                let switchedDevice = s.openedOutput != capture.outputDevice
                s.capture = capture
                s.openedOutput = capture.outputDevice
                s.formatListener = Self.listenFormat(of: capture, queue: queue, recovery: recovery)
                return .reopened(switchedDevice: switchedDevice)
            } catch {
                Self.log.error("tap を作り直せません: \(String(describing: type(of: error)), privacy: .public)・code \((error as NSError).code, privacy: .public)")
                return .failed
            }
        }
        Self.log.info("出力の機器か tap の形式の知らせを受けました（\(String(describing: outcome), privacy: .public)）")
        return outcome
    }

    private static func continues(_ capture: ProcessTapCapture, output: AudioObjectID?) -> Bool {
        let opened = OpenedAudio(device: capture.outputDevice, shape: AudioShape(sampleRate: capture.format.sampleRate, channels: capture.format.channelCount))
        let now = output.flatMap { device in capture.currentShape().map { OpenedAudio(device: device, shape: $0) } }
        return DeviceChange.reaction(opened: opened, now: now, running: true) == .keep
    }

    // Core Audio のプロパティの知らせはキューを求める
    // swiftlint:disable:next dispatch_queue
    private static func listenFormat(of capture: ProcessTapCapture, queue: DispatchQueue, recovery: DeviceRecovery) -> CoreAudioListener? {
        CoreAudioListener(object: capture.tapID, selector: kAudioTapPropertyFormat, queue: queue) {
            recovery.trigger()
        }
    }
}
