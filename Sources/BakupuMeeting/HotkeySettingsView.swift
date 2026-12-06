import DesignSystem
import AppKit
import Carbon.HIToolbox
import ComposableArchitecture
import MeetingDomain
import MeetingFeature
import SwiftUI

struct HotkeySettingsSection: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        Section(MeetingText.hotkeySection.text) {
            Toggle(MeetingText.hotkeyEnabled.text, isOn: Binding(
                get: { store.hotkeys.settings.enabled },
                set: { store.send(.hotkey(.enabledToggled($0))) }
            ))
            Text(MeetingText.hotkeyHint.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(HotkeyCommand.allCases, id: \.self) { command in
                HotkeyRow(store: store, command: command)
            }
            if let rejection = store.hotkeys.rejection {
                Text(rejection.message.text).font(.callout).foregroundStyle(MeetingTheme.danger)
            }
        }
    }
}

private struct HotkeyRow: View {
    let store: StoreOf<MeetingFeature>
    let command: HotkeyCommand
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(command.title.text)
                Spacer()
                Button(recording ? MeetingText.hotkeyRecordPrompt.text : store.hotkeys.settings.combo(command).display) {
                    recording ? stop() : record()
                }
                .monospaced()
                Button(MeetingText.hotkeyReset.text) { store.send(.hotkey(.resetTapped(command))) }
                    .disabled(store.hotkeys.settings.combo(command) == HotkeySettings.defaults[command])
            }
            .disabled(!store.hotkeys.settings.enabled)
            if store.hotkeys.settings.enabled, store.hotkeys.unregistered.contains(command) {
                Text(MeetingText.hotkeyUnregistered.text).font(.callout).foregroundStyle(MeetingTheme.danger)
            }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
                return nil
            }
            store.send(.hotkey(.comboRecorded(command, KeyCombo(event: event))))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

extension KeyCombo {
    init(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: Set<HotkeyModifier> = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        self.init(keyCode: UInt32(event.keyCode), key: event.charactersIgnoringModifiers ?? "", modifiers: modifiers)
    }
}
