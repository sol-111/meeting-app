import ComposableArchitecture
import DesignSystem
import MeetingFeature
import SwiftUI

struct MeetingMenuBarLabel: View {
    let store: StoreOf<MeetingFeature>
    let router: MeetingWindowRouter

    var body: some View {
        Image(systemName: HealthDisplay.menuBarSymbol(recording: store.liveRoomID != nil, level: store.health.level, ready: store.ready))
            .accessibilityLabel(HealthDisplay.menuBarLabel(recording: store.liveRoomID != nil, level: store.health.level))
            .attachWindowRouter(router)
    }
}

struct MeetingMenuBarMenu: View {
    let store: StoreOf<MeetingFeature>
    let guide: GuideNavigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let id = store.liveRoomID {
            // メニューバーは画面共有・スクショに映るので、会議名は出さない
            Text(MeetingText.recording.text)
            Button(MeetingText.menuStop.text) { store.send(.stopTapped) }
                .keyboardShortcut(store.hotkeys.active(.toggleRecording)?.shortcut)
                .disabled(!store.isRecording)
            Button(MeetingText.menuOpenRoom.text) { store.send(.openTapped(id)) }
            Button(MeetingText.floatingShow.text) { store.send(.floating(.shown)) }
                .keyboardShortcut(store.hotkeys.active(.toggleFloating)?.shortcut)
                .disabled(!store.floating.hiddenWhileRecording)
        } else {
            Button(MeetingText.menuStart.text) { store.send(.startTapped) }
                .keyboardShortcut(store.hotkeys.active(.toggleRecording)?.shortcut)
                .disabled(!store.isIdle)
        }
        if !store.ready.isEmpty {
            Divider()
            // 知らせの中身（会議名）はメニューに出さず、件数だけ出して一覧の窓へ案内する
            Button("\(MeetingText.readyNotice.text)（\(store.ready.count)）") {
                NSApp.activate()
                openWindow(id: MeetingWindow.main)
            }
        }
        Divider()
        Button(MeetingText.menuOpenList.text) {
            NSApp.activate()
            openWindow(id: MeetingWindow.main)
        }
        Divider()
        Toggle(MeetingText.detectionEnabled.text, isOn: Binding(
            get: { store.detection.settings.enabled },
            set: { store.send(.detection(.enabledToggled($0))) }
        ))
        Button(MeetingText.menuGuide.text) {
            guide.topic = .meeting
            NSApp.activate()
            openWindow(id: MeetingWindow.guide)
        }
        SettingsLink { Text(MeetingText.menuSettings.text) }
        Divider()
        Button(MeetingText.menuQuit.text) { NSApp.terminate(nil) }
    }
}

