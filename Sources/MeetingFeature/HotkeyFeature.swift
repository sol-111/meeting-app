import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
import SwiftUI

public struct HotkeyState: Equatable, Sendable {
    public var settings = HotkeySettings()
    public var unregistered: Set<HotkeyCommand> = []
    public var rejection: HotkeyRejection?

    public init(settings: HotkeySettings = HotkeySettings(), unregistered: Set<HotkeyCommand> = [], rejection: HotkeyRejection? = nil) {
        self.settings = settings
        self.unregistered = unregistered
        self.rejection = rejection
    }

    public func active(_ command: HotkeyCommand) -> KeyCombo? {
        guard settings.enabled, !unregistered.contains(command) else { return nil }
        return settings.combo(command)
    }
}

public enum HotkeyOutcome: Equatable, Sendable {
    case start
    case stop
    case showFloating
    case toggleFloatingSize
    case ignored(HotkeyIgnored)
}

public enum HotkeyIgnored: String, Equatable, Sendable {
    case disabled
    case starting
    case stopping
    case notRecording
}

extension MeetingFeature.State {
    public func hotkeyOutcome(_ command: HotkeyCommand) -> HotkeyOutcome {
        guard hotkeys.settings.enabled else { return .ignored(.disabled) }
        switch (command, phase) {
        case (.toggleRecording, .idle):
            return .start
        case (.toggleRecording, .starting):
            return .ignored(.starting)
        case (.toggleRecording, .recording):
            return .stop
        case (.toggleRecording, .stopping):
            return .ignored(.stopping)
        case (.toggleFloating, .idle):
            return .ignored(.notRecording)
        case (.toggleFloating, .starting), (.toggleFloating, .recording), (.toggleFloating, .stopping):
            return floating.hiddenWhileRecording ? .showFloating : .toggleFloatingSize
        }
    }
}

extension KeyCombo {
    public var shortcut: KeyboardShortcut? {
        guard key.count == 1, let character = key.lowercased().first else { return nil }
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: flags)
    }
}

extension HotkeyCommand {
    public var title: MeetingText {
        switch self {
        case .toggleRecording: .hotkeyToggleRecording
        case .toggleFloating: .hotkeyToggleFloating
        }
    }
}

extension HotkeyRejection {
    public var message: MeetingText {
        switch self {
        case .needsCommandOrControl: .hotkeyRejectedModifier
        case .unsupportedKey: .hotkeyRejectedKey
        case .taken: .hotkeyRejectedTaken
        }
    }
}

extension MeetingFeature {
    static let hotkeyLog = AppLog.logger("MeetingHotkey")

    @CasePathable
    public enum HotkeyAction: Sendable {
        case pressed(HotkeyCommand)
        case registered(unregistered: Set<HotkeyCommand>)
        case enabledToggled(Bool)
        case comboRecorded(HotkeyCommand, KeyCombo)
        case resetTapped(HotkeyCommand)
        case saveFailed
    }

    func hotkey(_ action: HotkeyAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .pressed(command):
            let outcome = state.hotkeyOutcome(command)
            Self.hotkeyLog.info("全体のショートカット \(command.rawValue, privacy: .public): \(String(describing: outcome), privacy: .public)")
            switch outcome {
            case .start:
                if state.detection.offer != nil { state.detection.dismiss() }
                return .send(.startTapped)
            case .stop:
                return .send(.stopTapped)
            case .showFloating:
                return .send(.floating(.shown))
            case .toggleFloatingSize:
                return .send(.floating(.collapseToggled))
            case .ignored:
                return .none
            }

        case let .registered(unregistered):
            state.hotkeys.unregistered = unregistered
            return .none

        case let .enabledToggled(on):
            var settings = state.hotkeys.settings
            settings.enabled = on
            return changeHotkeys(settings, &state)

        case let .comboRecorded(command, combo):
            do {
                return changeHotkeys(try state.hotkeys.settings.changing(command, to: combo), &state)
            } catch {
                state.hotkeys.rejection = error
                return .none
            }

        case let .resetTapped(command):
            return changeHotkeys(state.hotkeys.settings.resetting(command), &state)

        case .saveFailed:
            state.banner = .hotkeySaveFailed
            return .none
        }
    }

    private func changeHotkeys(_ settings: HotkeySettings, _ state: inout State) -> Effect<Action> {
        state.hotkeys.settings = settings
        state.hotkeys.rejection = nil
        return .run { [meeting] send in
            do {
                try await meeting.saveHotkeys(settings)
            } catch {
                Self.hotkeyLog.error("全体のショートカットの設定を保存できません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.hotkey(.saveFailed))
            }
        }
    }
}
