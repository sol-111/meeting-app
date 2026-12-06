import CoreAudio
import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing

/// この Mac の機器を読むだけ（開かない・書き換えない）。機器が無い Mac でも落ちないように、在るときだけ中身を見る
@Suite struct AudioDevicesTests {
    @Test func 既定の出力の種類と名前と標本化周波数を読める() {
        guard let output = AudioDevices.defaultOutput() else { return }
        #expect(AudioDevices.transport(output) != nil)
        #expect(AudioDevices.name(output).isEmpty == false)
        #expect((AudioDevices.nominalSampleRate(output) ?? 0) > 0)
        #expect(AudioDevices.outputLooksHFP() == MicrophoneSelection.isLikelyHFP(
            output: AudioDevices.transport(output), outputSampleRate: AudioDevices.nominalSampleRate(output)
        ))
    }

    @Test func 内蔵マイクは入力を持つ内蔵の機器で何度読んでも同じ() {
        guard let builtIn = AudioDevices.builtInInput() else { return }
        #expect(AudioDevices.transport(builtIn) == .builtIn)
        #expect(AudioDevices.hasInput(builtIn))
        #expect(AudioDevices.builtInInput() == builtIn)
        #expect(AudioDevices.uid(builtIn).isEmpty == false)
    }

    @Test func 開くマイクは判定どおりの機器になる() throws {
        let builtIn = AudioDevices.builtInInput()
        if let defaultInput = AudioDevices.defaultInput() {
            #expect(try MicrophoneSource.resolve(.systemDefault) == MicrophoneSource.Opened(device: defaultInput, pinned: false))
        }
        if let builtIn {
            #expect(try MicrophoneSource.resolve(.builtIn) == MicrophoneSource.Opened(device: builtIn, pinned: true))
        }
    }

    @Test func 無い機器は読めない値として扱う() {
        let missing = AudioObjectID(0xFFFF_FFF0)
        #expect(AudioDevices.transport(missing) == nil)
        #expect(AudioDevices.name(missing) == "")
        #expect(AudioDevices.nominalSampleRate(missing) == nil)
        #expect(AudioDevices.hasInput(missing) == false)
        #expect(AudioDevices.uid(missing) == "")
        #expect(AudioDevices.inputDataSource(missing) == nil)
    }
}

/// マイクの開き方の判定（機器には触らない）
@Suite struct MicrophoneSourceTests {
    static let builtIn = AudioObjectID(90)
    static let bluetooth = AudioObjectID(70)
    static let aggregate = AudioObjectID(60)

    static func transport(_ id: AudioObjectID) -> AudioTransport? {
        switch id {
        case builtIn: .builtIn
        case bluetooth: .bluetooth
        case aggregate: .aggregate
        default: nil
        }
    }

    /// 自動で既定の入力（内蔵）を開いたあと Bluetooth がつながっても、機器は同じなので開き直さず、Bluetooth のマイクは開かない
    @Test func 自動はBluetoothがつながっても内蔵マイクを名指ししたまま開き直さない() throws {
        let before = try MicrophoneSource.resolve(.auto, builtIn: Self.builtIn, defaultInput: Self.builtIn, transport: Self.transport)
        #expect(before == MicrophoneSource.Opened(device: Self.builtIn, pinned: false))
        let after = try MicrophoneSource.resolve(.auto, builtIn: Self.builtIn, defaultInput: Self.bluetooth, transport: Self.transport)
        #expect(after == MicrophoneSource.Opened(device: Self.builtIn, pinned: true))
        #expect(MicrophoneSource.keeps(before, desired: after))
    }

    @Test func 自動は集約と読めない既定の入力を開かない() throws {
        for input in [Self.aggregate, AudioObjectID(1)] {
            #expect(try MicrophoneSource.resolve(.auto, builtIn: Self.builtIn, defaultInput: input, transport: Self.transport).device == Self.builtIn)
            #expect(throws: StartFailure.microphoneBluetoothOnly) {
                try MicrophoneSource.resolve(.auto, builtIn: nil, defaultInput: input, transport: Self.transport)
            }
        }
        #expect(try MicrophoneSource.resolve(.systemDefault, builtIn: Self.builtIn, defaultInput: Self.bluetooth, transport: Self.transport).device == Self.bluetooth)
        #expect(throws: StartFailure.microphoneUnavailable) {
            try MicrophoneSource.resolve(.systemDefault, builtIn: Self.builtIn, defaultInput: nil, transport: Self.transport)
        }
    }

    @Test func 機器が変われば開き直し決められなければ開き直す() {
        let opened = MicrophoneSource.Opened(device: Self.builtIn, pinned: true)
        #expect(MicrophoneSource.keeps(opened, desired: MicrophoneSource.Opened(device: Self.bluetooth, pinned: false)) == false)
        #expect(MicrophoneSource.keeps(opened, desired: nil) == false)
        #expect(MicrophoneSource.keeps(nil, desired: opened) == false)
    }

    @Test func 形式が0か機器の公称の周波数と食い違えば開かない() {
        let ok = AudioShape(sampleRate: 48000, channels: 1)
        #expect(DeviceInput.opens(ok, nominalSampleRate: 48000))
        #expect(DeviceInput.opens(AudioShape(sampleRate: 48000, channels: 2), nominalSampleRate: nil))
        #expect(DeviceInput.opens(ok, nominalSampleRate: 0))
        #expect(DeviceInput.opens(ok, nominalSampleRate: 16000) == false)
        #expect(DeviceInput.opens(AudioShape(sampleRate: 0, channels: 1), nominalSampleRate: nil) == false)
        #expect(DeviceInput.opens(AudioShape(sampleRate: 48000, channels: 0), nominalSampleRate: nil) == false)
    }
}
