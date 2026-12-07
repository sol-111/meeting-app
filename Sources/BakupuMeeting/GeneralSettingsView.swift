import AppKit
import DesignSystem
import AppLogging
import ComposableArchitecture
import MeetingFeature
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    private static let log = AppLog.logger("MeetingLoginItem")
    let store: StoreOf<MeetingFeature>
    /// 承認待ち（`.requiresApproval`）も入として出す。ad-hoc 署名だと macOS が承認を求めることがあり、
    /// `.enabled` だけを入とすると、入にしたのに窓を開き直すと切に戻って見える
    @State private var status = SMAppService.mainApp.status
    @State private var failed = false

    private var launchAtLogin: Bool { status == .enabled || status == .requiresApproval }

    var body: some View {
        Form {
            SelfProfileSection(store: store.scope(state: \.profile, action: \.profile))
            Toggle(MeetingText.loginItem.text, isOn: Binding(get: { launchAtLogin }, set: { change($0) }))
            Text(MeetingText.loginItemHint.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if status == .requiresApproval {
                Text(MeetingText.loginItemNeedsApproval.text).font(.callout).foregroundStyle(MeetingTheme.warning).fixedSize(horizontal: false, vertical: true)
                Button(MeetingText.loginItemOpenSettings.text) { SMAppService.openSystemSettingsLoginItems() }
            }
            if failed {
                Text(MeetingText.loginItemFailed.text).font(.callout).foregroundStyle(MeetingTheme.danger)
            }
            Toggle(MeetingText.floatingWhileRecording.text, isOn: Binding(
                get: { store.floating.whileRecording }, set: { store.send(.floating(.whileRecordingChanged($0))) }
            ))
            Text(MeetingText.floatingWhileRecordingHint.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HotkeySettingsSection(store: store)
            VoiceSettingsSection(store: store.scope(state: \.voice, action: \.voice))
        }
        .formStyle(.grouped)
        .padding(12)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        status = SMAppService.mainApp.status
    }

    private func change(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            failed = false
        } catch {
            Self.log.error("ログイン項目を変えられません: \(String(describing: type(of: error)), privacy: .public)")
            failed = true
        }
        refresh()
        Self.log.info("ログイン項目の状態: \(String(describing: status), privacy: .public)")
    }
}
