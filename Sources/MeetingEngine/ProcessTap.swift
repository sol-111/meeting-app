import AppLogging
import AVFAudio
import CoreAudio
import Foundation
import MeetingDomain
import Synchronization

public enum TapTarget: Sendable, Equatable {
    case bundleIDs([String])
    case processes([UInt32])
    case allExceptSelf
}

public enum ProcessTapError: Error, Equatable, Sendable {
    case coreAudio(operation: String, status: Int32)
    case noProcesses
    case unsupportedFormat
}

public enum AudioProcessList {
    public static func current() throws -> [AudioProcess] {
        let ids: [AudioObjectID] = try CoreAudioProperty.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return ids.compactMap { id in
            do {
                let pid: pid_t = try CoreAudioProperty.value(id, kAudioProcessPropertyPID, default: 0)
                let bundleID = try CoreAudioProperty.string(id, kAudioProcessPropertyBundleID)
                let output: UInt32 = try CoreAudioProperty.value(id, kAudioProcessPropertyIsRunningOutput, default: 0)
                let input: UInt32 = try CoreAudioProperty.value(id, kAudioProcessPropertyIsRunningInput, default: 0)
                return AudioProcess(objectID: id, pid: pid, bundleID: bundleID, isRunningOutput: output != 0, isRunningInput: input != 0)
            } catch {
                return nil
            }
        }
    }

    static func selfObjectID() throws -> AudioObjectID {
        var pid = getpid()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: "TranslatePIDToProcessObject", status: status) }
        return object
    }
}

public final class ProcessTapCapture {
    private static let log = AppLog.logger("ProcessTap")

    public let format: AVAudioFormat
    let tapID: AudioObjectID
    let outputDevice: AudioObjectID
    private let aggregateID: AudioObjectID
    private var procID: AudioDeviceIOProcID?
    private let box: CaptureBox
    // AudioDeviceCreateIOProcIDWithBlock は IO のブロックを回すキューを求める
    // swiftlint:disable:next dispatch_queue
    private let queue = DispatchQueue(label: EngineNames.queue("process-tap"))

    final class CaptureBox: Sendable {
        let state: Mutex<CaptureState>
        init(_ initial: consuming CaptureState) { state = Mutex(initial) }
    }

    struct CaptureState: ~Copyable {
        var file: AVAudioFile?
        var sumSquares: Float = 0
        var sampleCount = 0
        var framesInSecond = 0
        var writeFailures = 0
    }

    /// - Parameter onBuffer: バッファは呼び出しの間だけ有効（中で写す）
    public init(
        target: TapTarget,
        recordTo: URL?,
        onSecond: @escaping @Sendable (Float) -> Void,
        onBuffer: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)? = nil
    ) throws {
        let description = try Self.tapDescription(target)

        var tap = AudioObjectID(kAudioObjectUnknown)
        try Self.check("AudioHardwareCreateProcessTap", AudioHardwareCreateProcessTap(description, &tap))
        tapID = tap

        do {
            let outputDevice: AudioObjectID = try CoreAudioProperty.value(
                AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(kAudioObjectUnknown)
            )
            self.outputDevice = outputDevice
            let outputUID = try CoreAudioProperty.string(outputDevice, kAudioDevicePropertyDeviceUID)
            let aggregate = Self.aggregateDescription(outputUID: outputUID, tapUUID: description.uuid)
            var aggregateID = AudioObjectID(kAudioObjectUnknown)
            try Self.check("AudioHardwareCreateAggregateDevice", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))
            self.aggregateID = aggregateID
            do {
                var asbd: AudioStreamBasicDescription = try CoreAudioProperty.value(tap, kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
                let deviceRate = AudioDevices.nominalSampleRate(aggregateID) ?? AudioDevices.nominalSampleRate(outputDevice)
                asbd.mSampleRate = TapRate.delivered(tap: asbd.mSampleRate, device: deviceRate)
                guard let format = AVAudioFormat(streamDescription: &asbd), format.commonFormat == .pcmFormatFloat32 else {
                    throw ProcessTapError.unsupportedFormat
                }
                self.format = format
            } catch {
                Self.destroyAggregate(aggregateID)
                throw error
            }
        } catch {
            Self.destroyTap(tap)
            throw error
        }

        var initial = CaptureState()
        if let recordTo {
            do {
                initial.file = try AVAudioFile(forWriting: recordTo, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: format.isInterleaved)
            } catch {
                Self.destroyAggregate(aggregateID)
                Self.destroyTap(tap)
                throw error
            }
        }
        let box = CaptureBox(initial)
        self.box = box

        let format = self.format
        let sampleRate = Int(format.sampleRate)
        let block: AudioDeviceIOBlock = { _, inputData, inputTime, _, _ in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil) else { return }
            if let onBuffer {
                let host = inputTime.pointee.mHostTime
                onBuffer(buffer, host != 0 ? host : mach_absolute_time())
            }
            let frames = Int(buffer.frameLength)
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            var squares: Float = 0
            var count = 0
            for audioBuffer in list {
                guard let data = audioBuffer.mData else { continue }
                let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size)
                let rms = AudioLevel.rms(samples)
                squares += rms * rms * Float(samples.count)
                count += samples.count
            }
            let report: Float? = box.state.withLock { s in
                if let file = s.file {
                    do { try file.write(from: buffer) } catch { s.writeFailures += 1 }
                }
                s.sumSquares += squares
                s.sampleCount += count
                s.framesInSecond += frames
                guard s.framesInSecond >= sampleRate else { return nil }
                let rms = s.sampleCount > 0 ? (s.sumSquares / Float(s.sampleCount)).squareRoot() : 0
                s.sumSquares = 0
                s.sampleCount = 0
                s.framesInSecond = 0
                return AudioLevel.dbfs(rms: rms)
            }
            if let report { onSecond(report) }
        }
        var proc: AudioDeviceIOProcID?
        do {
            try Self.check("AudioDeviceCreateIOProcIDWithBlock", AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue, block))
            procID = proc
            try Self.check("AudioDeviceStart", AudioDeviceStart(aggregateID, proc))
        } catch {
            if let proc { AudioDeviceDestroyIOProcID(aggregateID, proc) }
            Self.destroyAggregate(aggregateID)
            Self.destroyTap(tap)
            throw error
        }
        Self.log.info("tap を始めました（\(format.sampleRate, privacy: .public) Hz・\(format.channelCount, privacy: .public) ch）")
    }

    func currentShape() -> AudioShape? {
        do {
            let asbd: AudioStreamBasicDescription = try CoreAudioProperty.value(tapID, kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
            let deviceRate = AudioDevices.nominalSampleRate(aggregateID) ?? AudioDevices.nominalSampleRate(outputDevice)
            return AudioShape(sampleRate: TapRate.delivered(tap: asbd.mSampleRate, device: deviceRate), channels: asbd.mChannelsPerFrame)
        } catch {
            Self.log.warning("tap の形式を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    public var writeFailures: Int { box.state.withLock { $0.writeFailures } }

    public func stop() {
        if let procID {
            let stopStatus = AudioDeviceStop(aggregateID, procID)
            if stopStatus != noErr { Self.log.error("AudioDeviceStop: \(stopStatus, privacy: .public)") }
            let destroyStatus = AudioDeviceDestroyIOProcID(aggregateID, procID)
            if destroyStatus != noErr { Self.log.error("AudioDeviceDestroyIOProcID: \(destroyStatus, privacy: .public)") }
            self.procID = nil
        }
        box.state.withLock { $0.file = nil }
        Self.destroyAggregate(aggregateID)
        Self.destroyTap(tapID)
    }

    static func tapDescription(
        _ target: TapTarget, excluding: () throws -> [AudioObjectID] = { [try AudioProcessList.selfObjectID()] }
    ) throws -> CATapDescription {
        let description: CATapDescription
        switch target {
        case .bundleIDs(let ids):
            guard !ids.isEmpty else { throw ProcessTapError.noProcesses }
            description = CATapDescription(stereoMixdownOfProcesses: [])
            description.bundleIDs = ids
            description.isProcessRestoreEnabled = true
        case .processes(let ids):
            guard !ids.isEmpty else { throw ProcessTapError.noProcesses }
            description = CATapDescription(stereoMixdownOfProcesses: ids.map { AudioObjectID($0) })
        case .allExceptSelf:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: try excluding())
        }
        description.name = EngineNames.device("meeting")
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        return description
    }

    static func aggregateDescription(outputUID: String, tapUUID: UUID) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: EngineNames.device("meeting tap"),
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: tapUUID.uuidString]],
        ]
    }

    private static func check(_ operation: String, _ status: OSStatus) throws {
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: operation, status: status) }
    }

    private static func destroyAggregate(_ id: AudioObjectID) {
        let status = AudioHardwareDestroyAggregateDevice(id)
        if status != noErr { log.error("AudioHardwareDestroyAggregateDevice: \(status, privacy: .public)") }
    }

    private static func destroyTap(_ id: AudioObjectID) {
        let status = AudioHardwareDestroyProcessTap(id)
        if status != noErr { log.error("AudioHardwareDestroyProcessTap: \(status, privacy: .public)") }
    }
}

/// tap の音が届く周波数。tap の形式（kAudioTapPropertyFormat）は出力の機器が Bluetooth の HFP（16 kHz）でも 48 kHz と答えるが、
/// 集約の機器の IO は出力の機器の周波数で回り、届く音もその周波数になる（docs/decisions/2026-12-03_microphone-auhal.md）
enum TapRate {
    static func delivered(tap: Double, device: Double?) -> Double {
        guard let device, device > 0 else { return tap }
        return device
    }
}

enum CoreAudioProperty {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, default initial: T) throws -> T {
        var address = address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: "GetProperty \(selector)", status: status) }
        return value
    }

    static func array<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [T] {
        var address = address(selector)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size)
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: "GetPropertyDataSize \(selector)", status: status) }
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { pointer.deallocate() }
        status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer)
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: "GetProperty \(selector)", status: status) }
        return Array(UnsafeBufferPointer(start: pointer, count: Int(size) / MemoryLayout<T>.stride))
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr else { throw ProcessTapError.coreAudio(operation: "GetProperty \(selector)", status: status) }
        guard let value else { return "" }
        return value.takeRetainedValue() as String
    }
}
