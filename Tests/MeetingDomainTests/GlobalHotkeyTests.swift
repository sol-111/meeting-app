import Foundation
@testable import MeetingDomain
import Testing

@Suite struct GlobalHotkeyTests {
    let hyperR = KeyCombo(keyCode: HotkeySettings.keyCodeR, key: "r", modifiers: [.command, .option, .control])

    @Test func 既定は入で録音はControlOptionCommandRで浮いた窓はControlOptionCommandF() {
        let settings = HotkeySettings()
        #expect(settings.enabled)
        #expect(settings.combo(.toggleRecording).display == "⌃⌥⌘R")
        #expect(settings.combo(.toggleFloating).display == "⌃⌥⌘F")
        #expect(settings.combo(.toggleRecording) == hyperR)
    }

    @Test func Carbonの修飾キーの値に写す() {
        #expect(KeyCombo(keyCode: 0, key: "A", modifiers: [.command]).carbonModifiers == 0x100)
        #expect(KeyCombo(keyCode: 0, key: "A", modifiers: [.shift]).carbonModifiers == 0x200)
        #expect(KeyCombo(keyCode: 0, key: "A", modifiers: [.option]).carbonModifiers == 0x800)
        #expect(KeyCombo(keyCode: 0, key: "A", modifiers: [.control]).carbonModifiers == 0x1000)
        #expect(hyperR.carbonModifiers == 0x1900)
    }

    @Test func CommandかControlの無いキーと使えないキーは断る() {
        #expect(KeyCombo(keyCode: 15, key: "R", modifiers: [.option, .shift]).rejection == .needsCommandOrControl)
        #expect(KeyCombo(keyCode: 15, key: "", modifiers: [.command]).rejection == .unsupportedKey)
        #expect(KeyCombo(keyCode: 36, key: "\r", modifiers: [.command]).rejection == .unsupportedKey)
        #expect(KeyCombo(keyCode: 15, key: "ABCD", modifiers: [.command]).rejection == .unsupportedKey)
        #expect(KeyCombo(keyCode: 15, key: "R", modifiers: [.control]).rejection == nil)
    }

    @Test func 変えると覚えもう一方と同じキーは断り既定に戻すとぶつかる側も戻す() throws {
        let settings = HotkeySettings()
        let shiftR = KeyCombo(keyCode: 15, key: "R", modifiers: [.command, .shift, .option])
        let changed = try settings.changing(.toggleRecording, to: shiftR)
        #expect(changed.combo(.toggleRecording).display == "⌥⇧⌘R")
        #expect(throws: HotkeyRejection.taken(.toggleRecording)) { try changed.changing(.toggleFloating, to: shiftR) }
        #expect(throws: HotkeyRejection.needsCommandOrControl) {
            try settings.changing(.toggleFloating, to: KeyCombo(keyCode: 3, key: "F", modifiers: [.option]))
        }

        let floatingOnR = try changed.changing(.toggleFloating, to: hyperR)
        let reset = floatingOnR.resetting(.toggleRecording)
        #expect(reset.combo(.toggleRecording) == hyperR)
        #expect(reset.combo(.toggleFloating) == HotkeySettings.defaults[.toggleFloating])
    }

    @Test func 開始の選択に書いて読み戻せ古い形と壊れた形は既定で読む() throws {
        let shiftR = KeyCombo(keyCode: 15, key: "R", modifiers: [.command, .shift])
        let saved = MeetingPreferences(hotkeys: try HotkeySettings(enabled: false).changing(.toggleRecording, to: shiftR))
        let read = try MeetingPreferences.decode(MeetingPreferences.encode(saved))
        #expect(read == saved)
        #expect(read.hotkeys.combo(.toggleRecording).display == "⇧⌘R")

        let old = try MeetingPreferences.decode(Data(#"{"microphone":"auto"}"#.utf8))
        #expect(old.hotkeys == HotkeySettings())

        let broken = try MeetingPreferences.decode(Data(#"""
        {"hotkeys":{"enabled":"yes","combos":{"toggleRecording":{"keyCode":15,"key":"R","modifiers":["option"]},"nope":{"keyCode":1,"key":"S","modifiers":["command"]}}}}
        """#.utf8))
        #expect(broken.hotkeys == HotkeySettings())

        let clash = try MeetingPreferences.decode(Data(#"""
        {"hotkeys":{"combos":{"toggleFloating":{"keyCode":15,"key":"R","modifiers":["control","option","command"]}}}}
        """#.utf8))
        #expect(clash.hotkeys.combo(.toggleFloating) == HotkeySettings.defaults[.toggleFloating])
    }

    @Test func 乱れた入力を読んでも落ちず読めた組み合わせは必ず使え2つがぶつからない() {
        var random = SplitMix(seed: 0x484F_544B_4559)
        let pieces = [
            #"{"#, #"}"#, #"""#, #":"#, #","#, #"["#, #"]"#, "hotkeys", "combos", "enabled", "toggleRecording", "toggleFloating",
            "keyCode", "key", "modifiers", "command", "control", "option", "shift", "15", "3", "46", "R", "F", "M", "markImportant", "true", "null", "-1", "\u{0}", "あ",
        ]
        for _ in 0..<2_000 {
            let text = (0..<Int.random(in: 0...40, using: &random)).map { _ in pieces.randomElement(using: &random) ?? "" }.joined()
            guard let prefs = try? MeetingPreferences.decode(Data(text.utf8)) else { continue }
            for command in HotkeyCommand.allCases {
                #expect(prefs.hotkeys.combo(command).rejection == nil)
            }
            #expect(prefs.hotkeys.hasSharedKeys == false)
        }
    }

    @Test func 前の版の大事の印のキーは読まずに捨てる() throws {
        let json = #"{"enabled":true,"combos":{"markImportant":{"keyCode":46,"key":"M","modifiers":["control","option","command"]}}}"#
        let settings = try JSONDecoder().decode(HotkeySettings.self, from: Data(json.utf8))
        #expect(settings.enabled)
        #expect(settings.combo(.toggleRecording) == hyperR)
        #expect(settings.hasSharedKeys == false)
    }
}
