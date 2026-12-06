import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

public struct MeetingOfferView: View {
    let store: StoreOf<MeetingFeature>

    public init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    public var body: some View {
        if let app = store.detection.offer {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.title)
                        .foregroundStyle(MeetingTheme.danger)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.message(app)).font(.headline).fixedSize(horizontal: false, vertical: true)
                        Text(MeetingText.detectionHint.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let summary = SoundCheckDisplay.summary(store.soundCheck) {
                    Text(summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(MeetingText.soundCheck.text) { store.send(.soundCheck(.tapped)) }
                        .help(MeetingText.soundCheckHint.text)
                        .disabled(store.soundCheck.isRunning)
                    Spacer()
                    Button(MeetingText.dismiss.text) { store.send(.detection(.dismissTapped)) }
                        .keyboardShortcut(.cancelAction)
                    Button(MeetingText.detectionRecord.text) { store.send(.detection(.recordTapped)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.soundCheck.isRunning)
                }
            }
            .padding(14)
            .frame(width: 340)
        }
    }

    static func message(_ app: MeetingApp) -> String {
        app.displayName + (app.isBrowser ? MeetingText.detectionOfferBrowser.text : MeetingText.detectionOfferMeeting.text)
    }
}

public struct DetectionSettingsView: View {
    let store: StoreOf<MeetingFeature>

    public init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    public var body: some View {
        Form {
            Toggle(MeetingText.detectionEnabled.text, isOn: Binding(
                get: { store.detection.settings.enabled },
                set: { store.send(.detection(.enabledToggled($0))) }
            ))
            Text(MeetingText.detectionSettingsHint.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Section(MeetingText.detectionAppsLabel.text) {
                ForEach(MeetingApp.allCases, id: \.self) { app in
                    Toggle(app.displayName, isOn: Binding(
                        get: { store.detection.settings.apps.contains(app) },
                        set: { store.send(.detection(.appToggled(app, $0))) }
                    ))
                    .disabled(!store.detection.settings.enabled)
                }
                Text(MeetingText.detectionBrowserNote.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let banner = store.banner, banner == .detectionSaveFailed {
                NoticeRow(text: banner.text, color: MeetingTheme.warning) {
                    Button(MeetingText.dismiss.text) { store.send(.bannerDismissed) }
                }
            }
        }
        .formStyle(.grouped)
        .padding(12)
    }
}
