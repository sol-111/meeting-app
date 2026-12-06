import Foundation
@testable import MeetingDomain
import Testing

@Suite struct MicrophoneChoiceTests {
    @Test func 自動は既定の入力がBluetoothなら内蔵マイクを開く() {
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .bluetooth, builtInAvailable: true) == .builtIn)
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .bluetoothLE, builtInAvailable: true) == .builtIn)
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .builtIn, builtInAvailable: true) == .systemDefault)
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .usb, builtInAvailable: true) == .systemDefault)
    }

    @Test func 自動は種類の分からない既定の入力を開かず内蔵マイクにする() {
        for unsafe in [AudioTransport?.none, .aggregate, .virtual, .other] {
            #expect(MicrophoneSelection.target(choice: .auto, defaultInput: unsafe, builtInAvailable: true) == .builtIn)
            #expect(MicrophoneSelection.target(choice: .auto, defaultInput: unsafe, builtInAvailable: false) == .bluetoothOnly)
            #expect(MicrophoneSelection.target(choice: .systemDefault, defaultInput: unsafe, builtInAvailable: true) == .systemDefault)
        }
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .continuity, builtInAvailable: true) == .systemDefault)
    }

    @Test func 内蔵の入力が2つあれば本体のマイクをUIDの順で1つに決める() {
        let headset = MicrophoneSelection.BuiltInInput(id: 40, uid: "BuiltInHeadphoneInputDevice", isInternalMicrophone: false)
        let mic = MicrophoneSelection.BuiltInInput(id: 90, uid: "BuiltInMicrophoneDevice", isInternalMicrophone: true)
        #expect(MicrophoneSelection.preferredBuiltIn([headset, mic]) == mic)
        #expect(MicrophoneSelection.preferredBuiltIn([mic, headset]) == mic)
        let a = MicrophoneSelection.BuiltInInput(id: 7, uid: "A", isInternalMicrophone: false)
        let b = MicrophoneSelection.BuiltInInput(id: 3, uid: "B", isInternalMicrophone: false)
        #expect(MicrophoneSelection.preferredBuiltIn([b, a]) == a)
        #expect(MicrophoneSelection.preferredBuiltIn([a, b]) == a)
        #expect(MicrophoneSelection.preferredBuiltIn([]) == nil)
    }

    @Test func 明示した選び方に従う() {
        #expect(MicrophoneSelection.target(choice: .systemDefault, defaultInput: .bluetooth, builtInAvailable: true) == .systemDefault)
        #expect(MicrophoneSelection.target(choice: .builtIn, defaultInput: .usb, builtInAvailable: true) == .builtIn)
    }

    @Test func 内蔵マイクが無ければBluetooth以外の既定の入力を開きBluetoothなら開かない() {
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .usb, builtInAvailable: false) == .systemDefault)
        #expect(MicrophoneSelection.isSafeDefault(.bluetooth) == false && MicrophoneSelection.isSafeDefault(.bluetoothLE) == false)
        #expect(MicrophoneSelection.target(choice: .builtIn, defaultInput: .usb, builtInAvailable: false) == .systemDefault)
        #expect(MicrophoneSelection.target(choice: .auto, defaultInput: .bluetooth, builtInAvailable: false) == .bluetoothOnly)
        #expect(MicrophoneSelection.target(choice: .builtIn, defaultInput: .bluetoothLE, builtInAvailable: false) == .bluetoothOnly)
    }

    /// 会議アプリの音を邪魔しない: 「既定の入力」を選んだとき以外は、Bluetooth を含みうる機器を開かない
    @Test func 既定の入力を選ばない限りBluetoothのマイクを開かない() {
        let optional: [AudioTransport?] = AudioTransport.allCases.map(Optional.some) + [nil]
        for choice in MicrophoneChoice.allCases where choice != .systemDefault {
            for transport in optional where !MicrophoneSelection.isSafeDefault(transport) {
                for available in [true, false] {
                    #expect(MicrophoneSelection.target(choice: choice, defaultInput: transport, builtInAvailable: available) != .systemDefault)
                }
            }
        }
    }

    @Test func Bluetoothの出力が16kHz以下ならHFPとみなす() {
        #expect(MicrophoneSelection.isLikelyHFP(output: .bluetooth, outputSampleRate: 16000))
        #expect(MicrophoneSelection.isLikelyHFP(output: .bluetoothLE, outputSampleRate: 8000))
        #expect(MicrophoneSelection.isLikelyHFP(output: .bluetooth, outputSampleRate: 48000) == false)
        #expect(MicrophoneSelection.isLikelyHFP(output: .builtIn, outputSampleRate: 16000) == false)
        #expect(MicrophoneSelection.isLikelyHFP(output: .bluetooth, outputSampleRate: 0) == false)
        #expect(MicrophoneSelection.isLikelyHFP(output: .bluetooth, outputSampleRate: nil) == false)
        #expect(MicrophoneSelection.isLikelyHFP(output: nil, outputSampleRate: 16000) == false)
    }

    @Test func 機器の種類はCoreAudioの4文字の値から分ける() {
        // kAudioDeviceTransportTypeBluetooth = 'blue'・BuiltIn = 'bltn'・BluetoothLE = 'blea'・USB = 'usb '
        #expect(AudioTransport(code: 0x626C_7565) == .bluetooth)
        #expect(AudioTransport(code: 0x626C_746E) == .builtIn)
        #expect(AudioTransport(code: 0x626C_6561) == .bluetoothLE)
        #expect(AudioTransport(code: 0x7573_6220) == .usb)
        #expect(AudioTransport(code: 0) == .other)
    }

    @Test func 開始の選択は項目が無い知らない値なら自動にする() throws {
        #expect(try MeetingPreferences.decode(Data("{}".utf8)) == MeetingPreferences(microphone: .auto))
        #expect(try MeetingPreferences.decode(Data(#"{"microphone":"future"}"#.utf8)) == MeetingPreferences(microphone: .auto))
        let saved = MeetingPreferences(microphone: .builtIn)
        #expect(try MeetingPreferences.decode(MeetingPreferences.encode(saved)) == saved)
    }

    @Test func マイクの選択が無いか知らない値の会議の記録は自動として読む() throws {
        let old = Data(#"{"scene":"web","tags":[],"advisorEnabled":false,"extraNouns":[]}"#.utf8)
        #expect(try JSONDecoder().decode(MeetingSetup.self, from: old).microphone == .auto)
        let future = Data(#"{"scene":"web","tags":[],"advisorEnabled":false,"extraNouns":[],"microphone":"future"}"#.utf8)
        #expect(try JSONDecoder().decode(MeetingSetup.self, from: future).microphone == .auto)
        let setup = MeetingSetup(scene: .web, microphone: .systemDefault)
        #expect(try JSONDecoder().decode(MeetingSetup.self, from: JSONEncoder().encode(setup)) == setup)
    }
}
