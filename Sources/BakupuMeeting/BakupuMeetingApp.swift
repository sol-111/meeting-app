import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingClient
import MeetingFeature
import SwiftUI

@main
struct BakupuMeetingApp: App {
    @NSApplicationDelegateAdaptor(MeetingAppDelegate.self) private var appDelegate
    @State private var guide = GuideNavigation(topic: .meeting)

    var body: some Scene {
        Window(MeetingText.title.text, id: MeetingWindow.main) {
            MeetingView(store: appDelegate.store)
                .meetingGuideOpener(guide)
                .attachWindowRouter(appDelegate.router)
                .frame(minWidth: 860, minHeight: 520)
                .background(MeetingTheme.background)
                .preferredColorScheme(.dark)
            .tint(MeetingTheme.accent)
        }
        .commands {
            MeetingCommands(store: appDelegate.store, guide: guide)
        }

        WindowGroup(for: MeetingFeature.WindowID.self) { $window in
            if let window {
                MeetingRoomWindow(store: appDelegate.store, id: window.meetingID)
                    .meetingGuideOpener(guide)
                    .attachWindowRouter(appDelegate.router)
                    .frame(minWidth: 720, minHeight: 480)
                    .background(MeetingTheme.background)
                    .preferredColorScheme(.dark)
                    .tint(MeetingTheme.accent)
            }
        }
        .restorationBehavior(.disabled)
        .defaultWindowPlacement { _, context in
            MeetingWindowPlacement.room(in: context.defaultDisplay.visibleRect)
        }

        Window(MeetingText.quickOpenTitle.text, id: MeetingWindow.quickOpen) {
            QuickOpenView(store: appDelegate.store)
                .meetingGuideOpener(guide)
                .preferredColorScheme(.dark)
            .tint(MeetingTheme.accent)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)

        Window("Meeting の使い方", id: MeetingWindow.guide) {
            GuideView(navigation: guide, document: .meeting, topics: GuideTopic.meetingTopics)
                .frame(minWidth: 640, minHeight: 440)
                .background(MeetingTheme.background)
                .preferredColorScheme(.dark)
            .tint(MeetingTheme.accent)
        }

        MenuBarExtra {
            MeetingMenuBarMenu(store: appDelegate.store, guide: guide)
        } label: {
            MeetingMenuBarLabel(store: appDelegate.store, router: appDelegate.router)
        }

        Settings {
            TabView {
                Tab(MeetingText.settingsGeneralTab.text, systemImage: "gearshape") {
                    GeneralSettingsView(store: appDelegate.store)
                }
                Tab(MeetingText.settingsGlossaryTab.text, systemImage: "character.book.closed") {
                    GlossarySettingsView(store: appDelegate.store.scope(state: \.glossary, action: \.glossary))
                }
                Tab(MeetingText.settingsDetectionTab.text, systemImage: "waveform.badge.mic") {
                    DetectionSettingsView(store: appDelegate.store)
                }
                Tab(MeetingText.settingsMCPTab.text, systemImage: "point.3.connected.trianglepath.dotted") {
                    MCPSettingsView()
                }
            }
            .frame(minWidth: 760, minHeight: 540)
            .preferredColorScheme(.dark)
            .tint(MeetingTheme.accent)
        }
    }
}

enum MeetingWindow {
    static let main = "meeting-list"
    static let guide = "guide"
    static let quickOpen = "quick-open"
}

struct MeetingCommands: Commands {
    let store: StoreOf<MeetingFeature>
    let guide: GuideNavigation
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(MeetingText.menuStart.text) { store.send(.startTapped) }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!store.isIdle)
        }
        CommandMenu(MeetingText.menu.text) {
            Button(MeetingText.menuStop.text) { store.send(.stopTapped) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!store.isRecording)
            Divider()
            Button(MeetingText.menuOpenList.text) { openWindow(id: MeetingWindow.main) }
                .keyboardShortcut("0", modifiers: .command)
            Button(MeetingText.quickOpenMenu.text) { openWindow(id: MeetingWindow.quickOpen) }
                .keyboardShortcut("k", modifiers: .command)
            Button(MeetingText.menuOpenRoom.text) {
                if let id = store.liveRoomID { store.send(.openTapped(id)) }
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(store.liveRoomID == nil)
            Button(MeetingText.floatingShow.text) { store.send(.floating(.shown)) }
                .disabled(store.liveRoomID == nil || !store.floating.hiddenWhileRecording)
        }
        CommandGroup(replacing: .help) {
            Button("Meeting の使い方") {
                guide.topic = .meeting
                openWindow(id: MeetingWindow.guide)
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

private struct MeetingGuideOpener: ViewModifier {
    let guide: GuideNavigation
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .environment(\.openGuide, GuideOpener { [openWindow] topic in
                guide.topic = topic
                openWindow(id: MeetingWindow.guide)
            })
            .environment(\.openMeetingList, MeetingListOpener { [openWindow] in openWindow(id: MeetingWindow.main) })
    }
}

/// 会議の窓の最初の置き方。文字起こし（読みやすい幅 約 780）と Ask（360）が並んで収まる大きさで、画面の中央に出す。
/// 小さい画面では画面に収まるまで縮める（窓の最小 720×480 は下回らない）
enum MeetingWindowPlacement {
    static let roomPreferred = CGSize(width: 1280, height: 860)
    static let roomMinimum = CGSize(width: 720, height: 480)
    static let screenShare: CGFloat = 0.92

    static func room(in screen: CGRect) -> WindowPlacement {
        let width = max(roomMinimum.width, min(roomPreferred.width, screen.width * screenShare))
        let height = max(roomMinimum.height, min(roomPreferred.height, screen.height * screenShare))
        let origin = CGPoint(x: screen.midX - width / 2, y: screen.midY - height / 2)
        return WindowPlacement(origin, size: CGSize(width: width, height: height))
    }
}

extension View {
    func meetingGuideOpener(_ guide: GuideNavigation) -> some View {
        modifier(MeetingGuideOpener(guide: guide))
    }

}

@MainActor
final class MeetingAppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(initialState: MeetingFeature.State()) {
        MeetingFeature()
    }
    private(set) lazy var floatingPanel = MeetingFloatingPanel(store: store)
    private(set) lazy var router = MeetingWindowRouter(store: store)
    private(set) lazy var hotkeys = GlobalHotkeys(store: store)
    private let signals = TerminationSignals(close: { MeetingClient.liveValue.closeForTermination() })
    private let mainThreadWatch = MainThreadWatch(isRecording: { MeetingClient.liveValue.isRecording() })

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 最初の窓が出る前に、全部の窓を暗い見た目にする
        MeetingTheme.applyAppearance()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signals.start()
        mainThreadWatch.start()
        store.send(.task)
        floatingPanel.start()
        router.start()
        hotkeys.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await MeetingClient.liveValue.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
