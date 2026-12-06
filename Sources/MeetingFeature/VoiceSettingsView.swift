import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

/// 設定の窓（一般）の「自分の声」。対面・会議室の会議で、自分の声の話者に「自分」と付ける
public struct VoiceSettingsSection: View {
    @Bindable var store: StoreOf<VoiceFeature>

    public init(store: StoreOf<VoiceFeature>) {
        self.store = store
    }

    public var body: some View {
        Section(MeetingText.voiceSection.text) {
            Toggle(MeetingText.voiceMatching.text, isOn: Binding(get: { store.status.enabled }, set: { store.send(.enabledChanged($0)) }))
            Text(MeetingText.voiceMatchingHint.text)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LabeledContent(MeetingText.voiceLearned.text) {
                Text(statusText).foregroundStyle(store.status.learned ? MeetingTheme.text : MeetingTheme.secondary).monospacedDigit()
            }
            if store.enrolling {
                VStack(alignment: .leading, spacing: 6) {
                    Text(MeetingText.voiceEnrollRead.text).font(.callout).foregroundStyle(MeetingTheme.text).fixedSize(horizontal: false, vertical: true)
                    Text(MeetingText.voiceEnrollSentence.text)
                        .font(.system(size: 14))
                        .foregroundStyle(MeetingTheme.body)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
                        .fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: store.progress)
                        .accessibilityLabel(MeetingText.voiceEnrolling.text)
                }
            }
            HStack(spacing: 8) {
                Button(store.enrolling ? MeetingText.voiceEnrolling.text : MeetingText.voiceEnroll.text, systemImage: "waveform.badge.mic") {
                    store.send(.enrollTapped)
                }
                .disabled(store.enrolling || !store.status.enabled)
                Spacer()
                Button(MeetingText.voiceClear.text, systemImage: "trash") { store.send(.clearTapped) }
                    .buttonStyle(DangerButtonStyle(bordered: true, size: nil))
                    .disabled(!store.status.learned || store.enrolling)
                    .help(MeetingText.voiceClearHelp.text)
            }
            if let notice = store.notice {
                Text(Self.text(notice))
                    .font(.callout)
                    .foregroundStyle(Self.isFailure(notice) ? MeetingTheme.warning : MeetingTheme.success)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(MeetingText.voicePrivacy.text)
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await store.send(.task).finish() }
        .confirmationDialog(
            MeetingText.voiceClearConfirm.text,
            isPresented: Binding(get: { store.confirmingClear }, set: { if !$0 { store.send(.clearCancelled) } })
        ) {
            Button(MeetingText.voiceClear.text, role: .destructive) { store.send(.clearConfirmed) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.clearCancelled) }
        } message: {
            Text(MeetingText.voiceClearConfirmMessage.text)
        }
    }

    private var statusText: String {
        guard store.status.learned else { return MeetingText.voiceNotLearned.text }
        let date = store.status.updatedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—"
        return String(format: MeetingText.voiceLearnedValue.text, store.status.meetings, Int(store.status.seconds.rounded()), date)
    }

    static func isFailure(_ notice: VoiceFeature.Notice) -> Bool {
        switch notice {
        case .learned, .cleared: false
        case .failed, .writeFailed: true
        }
    }

    static func text(_ notice: VoiceFeature.Notice) -> String {
        switch notice {
        case .learned: MeetingText.voiceEnrollDone.text
        case .cleared: MeetingText.voiceCleared.text
        case .writeFailed: MeetingText.voiceWriteFailed.text
        case let .failed(failure):
            switch failure {
            case .busy: MeetingText.voiceEnrollBusy.text
            case .microphone: MeetingText.voiceEnrollMicrophone.text
            case .tooQuiet: MeetingText.voiceEnrollTooQuiet.text
            case .modelsMissing: MeetingText.voiceEnrollModels.text
            case .failed: MeetingText.voiceEnrollFailed.text
            }
        }
    }
}
