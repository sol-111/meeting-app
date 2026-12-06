import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

/// 録音中の会議の窓。上に赤い録音の帯、下に文字起こし（主）と Ask
struct LiveRoomView: View {
    let store: StoreOf<MeetingFeature>

    private var meta: String {
        guard let meta = store.recordingMeta else { return "" }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: meta.startedAt)
        let start = String(format: "%d:%02d 開始", clock.hour ?? 0, clock.minute ?? 0)
        return [start, MeetingDisplay.appBadge(meta)].joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RecordingBar(store: store)
            RecordingNotices(store: store)
            if let id = store.liveRoomID {
                RoomHeader(store: store, id: id, meta: meta, tags: store.recordingMeta?.setup.tags ?? []) { EmptyView() }
            }
            HStack(spacing: 0) {
                TranscriptList(store: store, numbered: true)
                    .frame(minWidth: 320, maxWidth: .infinity)
                AskColumn(store: store) {
                    if let id = store.recordingID {
                        ChatPanelView(store: store, scope: id, panel: store.liveChat)
                    }
                }
            }
        }
        .modifier(GlossaryDraftSheet(store: store))
    }
}

/// 録音中の赤い帯（録音中・経過・音の大きさ・録れているか・止める）
struct RecordingBar: View {
    let store: StoreOf<MeetingFeature>
    var openWindow: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 20) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(MeetingTheme.recording)
                        .frame(width: 10, height: 10)
                        .background(Circle().fill(MeetingTheme.recording.opacity(0.2)).frame(width: 18, height: 18))
                        .accessibilityHidden(true)
                    Text(store.phase == .stopping ? MeetingText.recordStopping.text : MeetingText.recording.text)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MeetingTheme.recordingLabel)
                        .lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(MeetingDisplay.elapsed(store.recordingStartedAt.map { context.date.timeIntervalSince($0) } ?? 0))
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(MeetingTheme.text)
                    }
                }
                HStack(spacing: 14) {
                    ForEach(AudioTrack.allCases, id: \.self) { track in
                        if let level = store.levels[track] {
                            LevelMeter(label: track == .mic ? MeetingText.roomMeterSelf.text : MeetingText.roomMeterRemote.text, dbfs: level)
                                .help(MeetingMessages.level(track).text)
                        }
                    }
                    HStack(spacing: 6) {
                        HealthDot(level: store.health.level)
                        Text(HealthDisplay.label(store.health.level).text).lineLimit(1)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                Spacer(minLength: 8)
                if let openWindow {
                    Button(MeetingText.openRecordingRoom.text, systemImage: "macwindow", action: openWindow)
                        .buttonStyle(GhostButtonStyle())
                }
                Button {
                    store.send(.stopTapped)
                } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 10, height: 10)
                        Text(MeetingText.roomStop.text)
                        Text("⌘⇧S").font(.system(size: 12, weight: .medium)).opacity(0.8)
                    }
                }
                .buttonStyle(StopButtonStyle())
                .disabled(store.phase == .stopping)
                .help(MeetingText.recordStop.text)
            }
            if let status = store.microphoneStatus {
                MicrophoneStatusLine(status: status)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(MeetingTheme.recordingBar)
        .overlay(alignment: .bottom) { Rectangle().fill(MeetingTheme.recordingBorder).frame(height: 1) }
    }
}

/// 録音中の知らせ（終わりの確かめ・次の会議・音が来ない・遅れ・録れ方）。帯の下に細く並べる
struct RecordingNotices: View {
    let store: StoreOf<MeetingFeature>

    private var any: Bool {
        store.detection.prompt != nil || store.askContinue != nil || store.microphoneSilent || store.remoteSilent != nil
            || store.lagging > 0 || HealthDisplay.summary(store.health) != nil
    }

    var body: some View {
        if any {
            VStack(alignment: .leading, spacing: 6) {
                if let prompt = store.detection.prompt {
                    NoticeRow(text: MeetingMessages.prompt(prompt), color: MeetingTheme.warning) {
                        Button(MeetingText.continueRecording.text) { store.send(.detection(.promptKeepTapped)) }
                        Button(MeetingMessages.promptStop(prompt).text) { store.send(.detection(.promptStopTapped)) }
                    }
                }
                if let reason = store.askContinue {
                    NoticeRow(text: MeetingMessages.ask(reason).text, color: MeetingTheme.warning) {
                        Button(MeetingText.continueRecording.text) { store.send(.continueTapped) }
                        Button(MeetingText.recordStop.text) { store.send(.stopTapped) }
                    }
                }
                if store.microphoneSilent {
                    NoticeRow(text: MeetingMessages.microphoneSilent(store.microphoneStatus), color: MeetingTheme.warning) { EmptyView() }
                }
                if let cause = store.remoteSilent {
                    NoticeRow(text: MeetingMessages.remoteSilent(cause).text, color: MeetingTheme.warning) {
                        if cause == .permission {
                            Button(MeetingText.openSettings.text) { SystemSettings.openPrivacy() }
                        }
                    }
                }
                if store.lagging > 0 {
                    NoticeRow(text: MeetingText.recognitionLagging.text, color: MeetingTheme.toolText) { EmptyView() }
                }
                if let line = HealthDisplay.summary(store.health) {
                    NoticeRow(text: line, color: store.health.level == .bad ? MeetingTheme.danger : MeetingTheme.warning) { EmptyView() }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
            .background(Color(hex: 0x16120F))
            .overlay(alignment: .bottom) { Rectangle().fill(MeetingTheme.border).frame(height: 1) }
        }
    }
}

struct HealthDot: View {
    let level: HealthLevel

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .help(HealthDisplay.label(level).text)
            .accessibilityLabel(HealthDisplay.label(level).text)
    }

    private var color: Color {
        switch level {
        case .good: MeetingTheme.success
        case .caution: MeetingTheme.warning
        case .bad: MeetingTheme.danger
        }
    }
}

/// 会議の窓の右の Ask の列（細く畳める）
struct AskColumn<Content: View>: View {
    let store: StoreOf<MeetingFeature>
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            if store.askCollapsed {
                VStack(spacing: 14) {
                    Button(MeetingText.askExpand.text, systemImage: "chevron.left") { store.send(.askCollapseToggled) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(MeetingTheme.secondary)
                        .help(MeetingText.askExpand.text)
                    AskMark(size: 18, thinking: false)
                    Spacer()
                }
                .padding(.top, 20)
                .frame(width: 40)
            } else {
                content
                    .padding(20)
                    .frame(minWidth: 340, idealWidth: 360, maxWidth: 380)
            }
        }
        .frame(maxHeight: .infinity)
        .background(MeetingTheme.panel)
        .overlay(alignment: .leading) { Rectangle().fill(MeetingTheme.border).frame(width: 1) }
    }
}
