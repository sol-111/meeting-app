import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

public struct MeetingFloatingView: View {
    let store: StoreOf<MeetingFeature>
    let openRoom: @MainActor () -> Void

    public init(store: StoreOf<MeetingFeature>, openRoom: @escaping @MainActor () -> Void) {
        self.store = store
        self.openRoom = openRoom
    }

    public var body: some View {
        switch store.floatingContent {
        case .hidden:
            EmptyView()
        case .offer:
            MeetingOfferView(store: store)
                .glassEffect(.regular.tint(MeetingTheme.background.opacity(0.55)), in: .rect(cornerRadius: FloatingStyle.cardRadius))
                .padding(FloatingStyle.shadowRoom)
        case .recording:
            FloatingRecordingView(store: store, openRoom: openRoom)
                .padding(FloatingStyle.shadowRoom)
        }
    }
}

enum FloatingStyle {
    static let cardRadius: CGFloat = 20
    static let shadowRoom: CGFloat = 6
    static let barWidth: CGFloat = 3
    static let barSpacing: CGFloat = 2
    static let barMinHeight: CGFloat = 3
    static let barMaxHeight: CGFloat = 16
    static let collapsedBars = 7
    static let expandedBars = 14
    static let expandedWidth: CGFloat = 340
}

struct FloatingRecordingView: View {
    let store: StoreOf<MeetingFeature>
    let openRoom: @MainActor () -> Void

    private var collapsed: Bool { store.floating.collapsed }

    var body: some View {
        Group {
            if collapsed {
                pill
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(.regular.tint(MeetingTheme.background.opacity(0.55)), in: .capsule)
            } else {
                card
                    .padding(14)
                    .frame(width: FloatingStyle.expandedWidth, alignment: .leading)
                    .glassEffect(.regular.tint(MeetingTheme.background.opacity(0.55)), in: .rect(cornerRadius: FloatingStyle.cardRadius))
            }
        }
        .animation(.easeOut(duration: 0.18), value: collapsed)
    }

    private var pill: some View {
        HStack(spacing: 10) {
            RecordingDot(active: store.isRecording)
            elapsed
            waves(bars: FloatingStyle.collapsedBars)
            stopButton
            toggleButton
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                RecordingDot(active: store.isRecording)
                elapsed
                Spacer(minLength: 0)
                iconButton(MeetingText.floatingOpenRoom.text, "macwindow", action: openRoom)
                stopButton
                toggleButton
                iconButton(MeetingText.floatingHide.text, "xmark") { store.send(.floating(.dismissed)) }
            }
            if let id = store.liveRoomID {
                Text(MeetingDisplay.title(id, meetings: store.meetings, recording: store.recordingMeta))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            waves(bars: FloatingStyle.expandedBars)
            lines
            warning
        }
    }

    private var elapsed: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(MeetingDisplay.elapsed(store.recordingStartedAt.map { context.date.timeIntervalSince($0) } ?? 0))
                .font(.callout.monospacedDigit().weight(.semibold))
                .contentTransition(.numericText())
        }
    }

    private func waves(bars: Int) -> some View {
        HStack(spacing: 8) {
            ForEach(AudioTrack.allCases, id: \.self) { track in
                if store.levels[track] != nil {
                    LevelWave(samples: Array(store.levelTrail.padded(track).suffix(bars)), tint: track == .mic ? MeetingTheme.accent : Color.primary.opacity(0.7))
                        .help(MeetingMessages.level(track).text)
                        .accessibilityLabel(MeetingMessages.level(track).text)
                }
            }
        }
    }

    private var stopButton: some View {
        Button {
            store.send(.stopTapped)
        } label: {
            Image(systemName: "stop.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(MeetingTheme.danger, in: .circle)
        }
        .buttonStyle(.plain)
        .disabled(!store.isRecording)
        .opacity(store.isRecording ? 1 : 0.5)
        .help(MeetingText.recordStop.text)
        .accessibilityLabel(MeetingText.recordStop.text)
    }

    private var toggleButton: some View {
        iconButton(
            collapsed ? MeetingText.floatingExpand.text : MeetingText.floatingCollapse.text,
            collapsed ? "chevron.down" : "chevron.up"
        ) { store.send(.floating(.collapseToggled)) }
    }

    private func iconButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .help(title)
    }

    @ViewBuilder private var lines: some View {
        let lines = FloatingSummary.lines(Array(store.utterances), partials: store.partials, selfName: store.profile.displayName)
        VStack(alignment: .leading, spacing: 4) {
            if lines.isEmpty {
                Text(store.phase == .stopping ? MeetingText.recordStopping.text : MeetingText.transcriptEmpty.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(lines) { line in
                Text("\(Text(line.speaker).foregroundStyle(.secondary))  \(line.text)")
                    .font(.caption)
                    .foregroundStyle(line.partial ? .secondary : .primary)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
        }
    }

    @ViewBuilder private var warning: some View {
        switch FloatingSummary.warning(
            prompt: store.detection.prompt, ask: store.askContinue, remoteSilent: store.remoteSilent, microphoneSilent: store.microphoneSilent,
            microphone: store.microphoneStatus, lagging: store.lagging, health: store.health
        ) {
        case let .prompt(prompt):
            VStack(alignment: .leading, spacing: 6) {
                Label(MeetingMessages.prompt(prompt), systemImage: "questionmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.warning)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(MeetingText.continueRecording.text) { store.send(.detection(.promptKeepTapped)) }
                    Button(MeetingMessages.promptStop(prompt).text) { store.send(.detection(.promptStopTapped)) }
                }
                .controlSize(.small)
            }
        case let .ask(reason):
            VStack(alignment: .leading, spacing: 6) {
                Label(MeetingMessages.ask(reason).text, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.warning)
                    .lineLimit(2)
                HStack {
                    Button(MeetingText.continueRecording.text) { store.send(.continueTapped) }
                    Button(MeetingText.recordStop.text) { store.send(.stopTapped) }
                }
                .controlSize(.small)
            }
        case let .note(text):
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(MeetingTheme.warning)
                .lineLimit(1)
        case nil:
            EmptyView()
        }
    }
}

struct RecordingDot: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(active ? MeetingTheme.danger : MeetingTheme.tertiary)
            .frame(width: 8, height: 8)
            .opacity(dim ? 0.4 : 1)
            .onAppear {
                guard active, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

struct LevelWave: View {
    let samples: [Double]
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: FloatingStyle.barSpacing) {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                Capsule()
                    .fill(tint.opacity(0.35 + 0.65 * sample))
                    .frame(
                        width: FloatingStyle.barWidth,
                        height: FloatingStyle.barMinHeight + sample * (FloatingStyle.barMaxHeight - FloatingStyle.barMinHeight)
                    )
            }
        }
        .frame(height: FloatingStyle.barMaxHeight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: samples)
    }
}
