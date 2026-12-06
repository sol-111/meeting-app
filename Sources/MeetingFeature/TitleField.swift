import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

struct MeetingTitleField: View {
    let store: StoreOf<MeetingFeature>
    let id: String
    @State private var text = ""
    @FocusState private var focused: Bool

    private var meta: MeetingMeta? {
        store.meetings.first { $0.id == id }?.meta ?? store.recordingMeta.flatMap { $0.id == id ? $0 : nil }
    }

    var body: some View {
        TextField(
            MeetingText.titleLabel.text,
            text: $text,
            prompt: Text(MeetingDisplay.title(id, meetings: store.meetings, recording: store.recordingMeta))
        )
        .textFieldStyle(.plain)
        .font(.system(size: 22, weight: .semibold))
        .foregroundStyle(MeetingTheme.text)
        .focused($focused)
        .help(MeetingText.titleEditHint.text)
        .onSubmit { store.send(.title(.submitted(meetingID: id, text))) }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { store.send(.title(.submitted(meetingID: id, text))) }
        }
        .onChange(of: meta?.title, initial: true) { _, title in
            if !focused { text = title ?? "" }
        }
    }
}
