import AppLogging
import CoreAudio
import Foundation
import MeetingDomain

/// 入出力の機器を読む（docs/decisions/2026-11-30_meeting-minutes.md「Bluetooth のヘッドセット」）。読めなければ nil にしてログに残す
enum AudioDevices {
    private static let log = AppLog.logger("AudioDevices")

    static func defaultInput() -> AudioObjectID? {
        device(kAudioHardwarePropertyDefaultInputDevice)
    }

    static func defaultOutput() -> AudioObjectID? {
        device(kAudioHardwarePropertyDefaultOutputDevice)
    }

    /// 入力を持つ内蔵の機器（内蔵マイク）。2 つ以上あれば `MicrophoneSelection.preferredBuiltIn` で 1 つに決める。蓋を閉じている・デスクトップの Mac では nil
    static func builtInInput() -> AudioObjectID? {
        let devices: [AudioObjectID]
        do {
            devices = try CoreAudioProperty.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        } catch {
            log.error("機器の一覧を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
        let candidates = devices.filter { transport($0) == .builtIn && hasInput($0) }.map { id in
            let uid = uid(id)
            return MicrophoneSelection.BuiltInInput(
                id: id, uid: uid, isInternalMicrophone: inputDataSource(id) == internalMicrophoneSource || uid.hasPrefix("BuiltInMicrophone")
            )
        }
        return MicrophoneSelection.preferredBuiltIn(candidates).map(\.id)
    }

    /// 入力のデータソースの「内蔵マイク」（'imic'）
    static let internalMicrophoneSource: UInt32 = 0x696D_6963

    static func uid(_ id: AudioObjectID) -> String {
        do {
            return try CoreAudioProperty.string(id, kAudioDevicePropertyDeviceUID)
        } catch {
            log.warning("機器の UID を読めません: \(String(describing: error), privacy: .public)")
            return ""
        }
    }

    /// 入力のデータソース（内蔵マイク・外部マイクなど）。持たない機器・読めなければ nil
    static func inputDataSource(_ id: AudioObjectID) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        guard status == noErr else {
            log.warning("入力のデータソースを読めません: \(status, privacy: .public)")
            return nil
        }
        return value
    }

    static func transport(_ id: AudioObjectID) -> AudioTransport? {
        do {
            return AudioTransport(code: try CoreAudioProperty.value(id, kAudioDevicePropertyTransportType, default: UInt32(0)))
        } catch {
            log.warning("機器の種類を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    static func name(_ id: AudioObjectID) -> String {
        do {
            return try CoreAudioProperty.string(id, kAudioObjectPropertyName)
        } catch {
            log.warning("機器の名前を読めません: \(String(describing: error), privacy: .public)")
            return ""
        }
    }

    static func nominalSampleRate(_ id: AudioObjectID) -> Double? {
        do {
            return try CoreAudioProperty.value(id, kAudioDevicePropertyNominalSampleRate, default: Float64(0))
        } catch {
            log.warning("標本化周波数を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// 入力の流れがある機器か
    static func hasInput(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size)
        guard status == noErr else {
            log.warning("入力の流れを読めません: \(status, privacy: .public)")
            return false
        }
        return size > 0
    }

    /// 出力のヘッドセットが HFP に落ちている見込みか
    static func outputLooksHFP() -> Bool {
        guard let output = defaultOutput() else { return false }
        return MicrophoneSelection.isLikelyHFP(output: transport(output), outputSampleRate: nominalSampleRate(output))
    }

    private static func device(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        do {
            let id: AudioObjectID = try CoreAudioProperty.value(AudioObjectID(kAudioObjectSystemObject), selector, default: AudioObjectID(kAudioObjectUnknown))
            return id == kAudioObjectUnknown ? nil : id
        } catch {
            log.error("既定の機器を読めません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
