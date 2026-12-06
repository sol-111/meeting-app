import AppLogging
@preconcurrency import AVFAudio
import AudioToolbox
import CoreAudio
import MeetingDomain
import Synchronization

enum DeviceInputError: Error, Equatable {
    case coreAudio(operation: String, status: OSStatus)
    case unusableShape(AudioShape, nominalSampleRate: Double?)
}

/// 入力の機器を 1 つ名指しして開く AUHAL。`AVAudioEngine` は名指しした機器を既定の入力の集約（CADefaultDeviceAggregate）へ
/// 戻すことがあり、Bluetooth のヘッドセットが既定の入力のとき内蔵マイクを開けなかった（docs/decisions/2026-12-03_microphone-auhal.md）
final class DeviceInput: Sendable {
    private static let log = AppLog.logger("DeviceInput")
    static let maximumFrames: AVAudioFrameCount = 4096

    let device: AudioObjectID
    let shape: AudioShape
    private nonisolated(unsafe) let unit: AudioUnit
    private let renderer: Renderer
    private let disposed = Atomic<Bool>(false)

    final class Renderer: Sendable {
        nonisolated(unsafe) let unit: AudioUnit
        let buffer: AVAudioPCMBuffer
        let deliver: @Sendable (AVAudioPCMBuffer, UInt64) -> Void

        init(unit: AudioUnit, buffer: AVAudioPCMBuffer, deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) {
            self.unit = unit
            self.buffer = buffer
            self.deliver = deliver
        }

        func render(
            flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, time: UnsafePointer<AudioTimeStamp>, bus: UInt32, frames: UInt32
        ) -> OSStatus {
            guard frames <= buffer.frameCapacity else { return kAudioUnitErr_TooManyFramesToProcess }
            buffer.frameLength = frames
            let status = AudioUnitRender(unit, flags, time, bus, frames, buffer.mutableAudioBufferList)
            guard status == noErr else { return status }
            let host = time.pointee.mHostTime
            deliver(buffer, host != 0 ? host : HostClock.now())
            return noErr
        }
    }

    init(device: AudioObjectID, deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) throws(DeviceInputError) {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw .coreAudio(operation: "AudioComponentFindNext", status: kAudioUnitErr_InvalidElement)
        }
        var created: AudioUnit?
        try Self.check("AudioComponentInstanceNew", AudioComponentInstanceNew(component, &created))
        guard let unit = created else { throw .coreAudio(operation: "AudioComponentInstanceNew", status: kAudioUnitErr_Uninitialized) }
        do throws(DeviceInputError) {
            var enable: UInt32 = 1
            var disable: UInt32 = 0
            try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, Self.inputElement, &enable)
            try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, Self.outputElement, &disable)
            var id = device
            try Self.set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id)
            let shape = try Self.deviceShape(unit)
            let nominal = AudioDevices.nominalSampleRate(device)
            guard Self.opens(shape, nominalSampleRate: nominal) else { throw DeviceInputError.unusableShape(shape, nominalSampleRate: nominal) }
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: shape.sampleRate, channels: shape.channels, interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.maximumFrames) else {
                throw DeviceInputError.unusableShape(shape, nominalSampleRate: nominal)
            }
            var stream = format.streamDescription.pointee
            try Self.set(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, Self.inputElement, &stream)
            var maximumFrames = UInt32(Self.maximumFrames)
            try Self.set(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFrames)
            let renderer = Renderer(unit: unit, buffer: buffer, deliver: deliver)
            var callback = AURenderCallbackStruct(
                inputProc: { context, flags, time, bus, frames, _ in
                    Unmanaged<Renderer>.fromOpaque(context).takeUnretainedValue().render(flags: flags, time: time, bus: bus, frames: frames)
                },
                inputProcRefCon: Unmanaged.passUnretained(renderer).toOpaque()
            )
            try Self.set(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback)
            try Self.check("AudioUnitInitialize", AudioUnitInitialize(unit))
            self.device = device
            self.shape = shape
            self.unit = unit
            self.renderer = renderer
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
        do {
            try start()
        } catch {
            dispose()
            throw error
        }
    }

    deinit {
        dispose()
    }

    func start() throws(DeviceInputError) {
        try Self.check("AudioOutputUnitStart", AudioOutputUnitStart(unit))
    }

    func stop() {
        dispose()
    }

    var isRunning: Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size)
        guard status == noErr else {
            Self.log.error("入力の audio unit が動いているか読めません: \(status, privacy: .public)")
            return false
        }
        return running != 0
    }

    var currentDevice: AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
        guard status == noErr else {
            Self.log.error("入力の audio unit の機器を読めません: \(status, privacy: .public)")
            return nil
        }
        return id
    }

    func currentShape() -> AudioShape? {
        do {
            return try Self.deviceShape(unit)
        } catch {
            Self.log.warning("入力の機器の形式を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func dispose() {
        guard !disposed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        let stopStatus = AudioOutputUnitStop(unit)
        if stopStatus != noErr { Self.log.error("AudioOutputUnitStop: \(stopStatus, privacy: .public)") }
        let uninitializeStatus = AudioUnitUninitialize(unit)
        if uninitializeStatus != noErr { Self.log.error("AudioUnitUninitialize: \(uninitializeStatus, privacy: .public)") }
        let disposeStatus = AudioComponentInstanceDispose(unit)
        if disposeStatus != noErr { Self.log.error("AudioComponentInstanceDispose: \(disposeStatus, privacy: .public)") }
    }

    static func opens(_ shape: AudioShape, nominalSampleRate: Double?) -> Bool {
        guard shape.sampleRate > 0, shape.channels > 0 else { return false }
        if let nominal = nominalSampleRate, nominal > 0, abs(nominal - shape.sampleRate) >= 1 { return false }
        return true
    }

    private static let inputElement: AudioUnitElement = 1
    private static let outputElement: AudioUnitElement = 0

    private static func deviceShape(_ unit: AudioUnit) throws(DeviceInputError) -> AudioShape {
        var stream = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check("StreamFormat", AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, inputElement, &stream, &size))
        return AudioShape(sampleRate: stream.mSampleRate, channels: stream.mChannelsPerFrame)
    }

    private static func set<T>(
        _ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: AudioUnitElement, _ value: inout T
    ) throws(DeviceInputError) {
        try check("AudioUnitSetProperty(\(property))", AudioUnitSetProperty(unit, property, scope, element, &value, UInt32(MemoryLayout<T>.size)))
    }

    private static func check(_ operation: String, _ status: OSStatus) throws(DeviceInputError) {
        guard status == noErr else { throw .coreAudio(operation: operation, status: status) }
    }
}
