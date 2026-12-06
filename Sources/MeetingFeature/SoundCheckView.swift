import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

struct SoundCheckSection: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button(MeetingText.soundCheck.text, systemImage: "waveform.badge.magnifyingglass") { store.send(.soundCheck(.tapped)) }
                    .help(MeetingText.soundCheckHint.text)
                    .disabled(!store.isIdle || store.soundCheck.isRunning)
                if store.soundCheck.isRunning { ProgressView().controlSize(.small) }
                Spacer()
                if store.soundCheck.report != nil || store.soundCheck == .unavailable {
                    Button(MeetingText.dismiss.text) { store.send(.soundCheck(.dismissed)) }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            switch store.soundCheck {
            case .idle:
                EmptyView()
            case .running, .unavailable:
                if let summary = SoundCheckDisplay.summary(store.soundCheck) {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            case let .done(report):
                ForEach(Array(report.items.enumerated()), id: \.offset) { _, item in
                    Label(SoundCheckDisplay.line(item), systemImage: SoundCheckDisplay.symbol(item.result))
                        .font(.caption)
                        .foregroundStyle(color(item.result))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func color(_ result: SoundCheck.Result) -> Color {
        switch result {
        case .pass: MeetingTheme.success
        case .warn: MeetingTheme.warning
        case .fail: MeetingTheme.danger
        }
    }
}
