import AppLogging
import Carbon.HIToolbox
import ComposableArchitecture
import MeetingDomain
import MeetingFeature
import Observation

@MainActor
final class GlobalHotkeys {
    private static let log = AppLog.logger("MeetingHotkey")
    private static let signature: OSType = 0x4D_54_4E_47
    private let store: StoreOf<MeetingFeature>
    private var handler: EventHandlerRef?
    private var registered: [HotkeyCommand: EventHotKeyRef] = [:]
    private var applied: HotkeySettings?

    init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    func start() {
        installHandler()
        track()
    }

    private func track() {
        let settings = withObservationTracking {
            store.hotkeys.settings
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        guard settings != applied else { return }
        applied = settings
        apply(settings)
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let read = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard read == noErr, let command = GlobalHotkeys.command(id.id) else { return OSStatus(eventNotHandledErr) }
            let hotkeys = Unmanaged<GlobalHotkeys>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { hotkeys.store.send(.hotkey(.pressed(command))) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr {
            Self.log.error("全体のショートカットの受け口を作れません: \(status, privacy: .public)")
        }
    }

    private func apply(_ settings: HotkeySettings) {
        for ref in registered.values { UnregisterEventHotKey(ref) }
        registered = [:]
        guard settings.enabled else {
            Self.log.info("全体のショートカットは切")
            store.send(.hotkey(.registered(unregistered: [])))
            return
        }
        var failed: Set<HotkeyCommand> = []
        for command in HotkeyCommand.allCases {
            let combo = settings.combo(command)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode, combo.carbonModifiers, EventHotKeyID(signature: Self.signature, id: Self.number(command)),
                GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref {
                registered[command] = ref
                Self.log.info("全体のショートカットを登録: \(command.rawValue, privacy: .public) \(combo.display, privacy: .public)")
            } else {
                failed.insert(command)
                Self.log.error("全体のショートカットを登録できません: \(command.rawValue, privacy: .public) \(combo.display, privacy: .public) \(status, privacy: .public)")
            }
        }
        store.send(.hotkey(.registered(unregistered: failed)))
    }

    private static func number(_ command: HotkeyCommand) -> UInt32 {
        UInt32((HotkeyCommand.allCases.firstIndex(of: command) ?? 0) + 1)
    }

    nonisolated private static func command(_ number: UInt32) -> HotkeyCommand? {
        let index = Int(number) - 1
        return HotkeyCommand.allCases.indices.contains(index) ? HotkeyCommand.allCases[index] : nil
    }
}
