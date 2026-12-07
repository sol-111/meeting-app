import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI
import TranscriptDomain
@preconcurrency import Translation

struct TranscriptList: View {
    static let bottomID = "transcript-bottom"
    static func partialID(_ channel: Channel) -> String { "partial-\(channel.rawValue)" }

    let store: StoreOf<MeetingFeature>
    var numbered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(MeetingText.transcriptHeader.text).foregroundStyle(MeetingTheme.secondary)
                Text("· " + MeetingText.roomRealtimeNote.text).fontWeight(.regular).foregroundStyle(MeetingTheme.tertiary)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if store.utterances.isEmpty && store.partials.isEmpty {
                            Text(MeetingText.transcriptEmpty.text).foregroundStyle(MeetingTheme.secondary).padding(12)
                        }
                        ForEach(Array(store.utterances.enumerated()), id: \.element.id) { index, utterance in
                            line(utterance, number: index + 1).id(utterance.id)
                        }
                        ForEach(Channel.allCases, id: \.self) { channel in
                            if let partial = store.partials[channel] {
                                let speaker = SpeakerLabel(channel: channel, number: nil)
                                let name = liveName(speaker)
                                TranscriptRow(
                                    name: name, initial: MeetingDisplay.speakerInitial(name, speaker: speaker),
                                    color: SpeakerStyle.color(speaker), time: MeetingText.transcriptSpeaking.text, dim: true,
                                    isSelf: speaker.channel == .me
                                ) {
                                    TranscriptBodyText(text: partial, dim: true)
                                }
                                .id(TranscriptList.partialID(channel))
                            }
                        }
                        Color.clear.frame(height: 1).id(TranscriptList.bottomID)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 24)
                }
                .scrollContentBackground(.hidden)
                .onChange(of: store.utterances.count) { _, _ in
                    guard !numbered || store.liveHighlighted.isEmpty else { return }
                    proxy.scrollTo(TranscriptList.bottomID, anchor: .bottom)
                }
                .onChange(of: store.partials.isEmpty) { _, _ in
                    guard !numbered || store.liveHighlighted.isEmpty else { return }
                    proxy.scrollTo(TranscriptList.bottomID, anchor: .bottom)
                }
                .onChange(of: store.liveHighlighted) { _, lines in
                    guard numbered else { return }
                    guard let number = lines.first else {
                        if let last = store.utterances.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                        return
                    }
                    guard store.utterances.indices.contains(number - 1) else { return }
                    withAnimation { proxy.scrollTo(store.utterances[number - 1].id, anchor: .center) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }

    /// 会議中の話者の名前（自分は設定の名前）
    private func liveName(_ speaker: SpeakerLabel) -> String {
        speaker.channel == .me ? store.profile.displayName : speaker.name(.live)
    }

    private func line(_ utterance: Utterance, number: Int) -> some View {
        let name = liveName(utterance.speaker)
        return TranscriptRow(
            name: name,
            initial: MeetingDisplay.speakerInitial(name, speaker: utterance.speaker),
            color: SpeakerStyle.color(utterance.speaker),
            time: LineNumbering.clock(utterance.start),
            number: numbered ? number : nil,
            highlighted: numbered && store.liveHighlighted.contains(number),
            isSelf: utterance.speaker.channel == .me
        ) {
            TranscriptBodyText(text: utterance.text)
            if let translated = store.translation.lines[utterance.id] {
                TranslatedText(text: translated)
            }
        }
    }
}

struct FinalizeLine: View {
    let state: FinalizeState
    let progress: FinalizeProgress?
    let hasAudio: Bool
    var audioSeconds: TimeInterval?
    var othersWaiting = 0

    var body: some View {
        let line = MeetingDisplay.finalizeLine(
            state: state, progress: progress, hasAudio: hasAudio, audioSeconds: audioSeconds, othersWaiting: othersWaiting
        )
        HStack(spacing: 6) {
            Text(line.status.text)
            if let failure = line.failure { Text(failure.text) }
            if let step = line.step { Text(step.text) }
            if let fraction = line.fraction { ProgressView(value: fraction).frame(width: 60) }
            if let estimate = line.estimate { Text(estimate) }
            if line.audioRetained { Text(MeetingText.audioRetained.text) }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// 音の大きさ（細い棒 5 本）
struct LevelMeter: View {
    let label: String
    let dbfs: Float
    private static let shape: [CGFloat] = [0.45, 0.85, 0.6, 1, 0.4]

    var body: some View {
        let fraction = MeetingDisplay.levelFraction(dbfs)
        HStack(spacing: 6) {
            Text(label)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(Self.shape.enumerated()), id: \.offset) { _, part in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(fraction > 0.02 ? MeetingTheme.meter : MeetingTheme.borderStrong)
                        .frame(width: 3, height: max(3, 14 * part * CGFloat(fraction)))
                }
            }
            .frame(height: 14, alignment: .bottom)
            .animation(.easeOut(duration: 0.15), value: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(fraction * 100))%")
    }
}

struct TagInput: View {
    @Bindable var store: StoreOf<MeetingFeature>
    @FocusState private var focused: Bool
    @State private var menu = TagMenu()
    @State private var hovered: Int?
    @State private var clicks = TagClickWatch()

    static let fieldWidth: CGFloat = 300
    static let rowHeight: CGFloat = 30

    enum Option: Hashable {
        case tag(String)
        case create(String)
    }

    private var options: [Option] {
        store.tagSuggestions.map(Option.tag) + (store.creatableTag.map { [Option.create($0)] } ?? [])
    }

    private var showsOptions: Bool { menu.shows(focused: focused, count: options.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(MeetingText.tagsLabel.text)
                GuideButton(.meetingTags)
                if store.tags.isEmpty {
                    Text(MeetingText.tagsNone.text).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.tags, id: \.self) { tag in
                            TagChip(tag: tag) { store.send(.tagToggled(tag)) }
                        }
                    }
                }
            }
            field
                .background(TagClickZone(clicks: clicks, zone: .field))
                .overlay(alignment: .topLeading) {
                    if showsOptions {
                        optionList
                            .background(TagClickZone(clicks: clicks, zone: .list))
                            .offset(y: Self.rowHeight + 6)
                    }
                }
                .zIndex(1)
            Text(MeetingText.tagsHint.text).font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: store.newTagText) { _, text in
            menu.textChanged(text, count: options.count)
        }
        .onChange(of: options.count) { _, count in
            menu.optionsChanged(count: count)
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { menu.close() }
        }
        .onAppear {
            clicks.start { click in menu.clicked(click, count: options.count) }
        }
        .onDisappear { clicks.stop() }
    }

    private var field: some View {
        HStack(spacing: 4) {
            TextField(MeetingText.tagNew.text, text: $store.newTagText.sending(\.newTagChanged))
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { menu.arrow(1, count: options.count, composing: Self.composing) ? .handled : .ignored }
                .onKeyPress(.upArrow) { menu.arrow(-1, count: options.count, composing: Self.composing) ? .handled : .ignored }
                .onKeyPress(.escape) { menu.escape(count: options.count, composing: Self.composing) ? .handled : .ignored }
            if !store.newTagText.isEmpty {
                Button(MeetingText.tagClear.text, systemImage: "xmark") { store.send(.newTagChanged("")) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: Self.fieldWidth, height: Self.rowHeight)
        .background(.background, in: .rect(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(focused ? MeetingTheme.accent : Color.secondary.opacity(0.4), lineWidth: focused ? 2 : 1)
        )
    }

    private static var composing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    private var optionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                Button {
                    pick(option)
                } label: {
                    row(option)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(
                            (menu.highlighted == index || hovered == index) ? MeetingTheme.accent.opacity(0.18) : Color.clear,
                            in: .rect(cornerRadius: 4)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }
            }
        }
        .padding(4)
        .frame(width: Self.fieldWidth, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 6))
        .shadow(radius: 6, y: 2)
    }

    @ViewBuilder private func row(_ option: Option) -> some View {
        switch option {
        case let .tag(tag):
            Label(tag, systemImage: "tag")
        case let .create(name):
            Label("\(MeetingText.tagCreate.text)「\(name)」", systemImage: "plus")
                .foregroundStyle(MeetingTheme.accent)
        }
    }

    private func submit() {
        if let highlighted = menu.highlighted, options.indices.contains(highlighted) {
            pick(options[highlighted])
        } else {
            store.send(.newTagSubmitted)
        }
        focused = true
        menu.close()
    }

    private func pick(_ option: Option) {
        switch option {
        case let .tag(tag): store.send(.tagPicked(tag))
        case .create: store.send(.newTagSubmitted)
        }
        menu.close()
    }
}

@MainActor
final class TagClickWatch {
    private var monitor: Any?
    private var zones: [TagMenu.Click: () -> NSView?] = [:]

    func register(_ zone: TagMenu.Click, _ view: NSView) {
        zones[zone] = { [weak view] in view }
    }

    func start(_ onClick: @escaping @MainActor (TagMenu.Click) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let window = event.window, point = event.locationInWindow
            MainActor.assumeIsolated {
                guard let self, let window, self.zones.values.contains(where: { $0()?.window === window }) else { return }
                onClick(self.zone(at: point))
            }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func zone(at point: NSPoint) -> TagMenu.Click {
        for zone in [TagMenu.Click.list, .field] {
            guard let view = zones[zone]?(), view.window != nil else { continue }
            if view.bounds.contains(view.convert(point, from: nil)) { return zone }
        }
        return .outside
    }
}

struct TagClickZone: NSViewRepresentable {
    let clicks: TagClickWatch
    let zone: TagMenu.Click

    final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = PassThrough()
        clicks.register(zone, view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        clicks.register(zone, nsView)
    }
}

struct TagChip: View {
    let tag: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(tag)
            Button(MeetingText.tagRemove.text, systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(MeetingTheme.accent.opacity(0.14), in: .capsule)
    }
}

struct SpeakerNamingSheet: View {
    @Bindable var store: StoreOf<MeetingFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(MeetingText.naming.text).font(.headline)
                GuideButton(.speakers)
            }
            Text(MeetingText.namingHint.text).font(.caption).foregroundStyle(.secondary)
            if let naming = store.naming {
                if naming.samples.isEmpty {
                    Text(MeetingText.namingEmpty.text).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(naming.samples) { sample in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(sample.label.name(.final)).bold().frame(width: 90, alignment: .leading)
                                        if naming.selfLabel == sample.label {
                                            HStack(spacing: 8) {
                                                SelfAvatarView(size: 20)
                                                Text(store.profile.displayName).foregroundStyle(MeetingTheme.text)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .accessibilityElement(children: .combine)
                                        } else {
                                            TextField(
                                                MeetingText.namingPlaceholder.text,
                                                text: Binding(
                                                    get: { store.naming?.drafts[sample.label] ?? "" },
                                                    set: { store.send(.nameEdited(sample.label, $0)) }
                                                )
                                            )
                                        }
                                        if VoiceSelfNaming.isTarget(sample.label.channel) {
                                            let isSelf = naming.selfLabel == sample.label
                                            Button(MeetingText.namingThisIsMe.text, systemImage: isSelf ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle") {
                                                store.send(.namingSelfToggled(sample.label))
                                            }
                                            .buttonStyle(GhostButtonStyle())
                                            .foregroundStyle(isSelf ? MeetingTheme.accent : MeetingTheme.body)
                                            .help(MeetingText.namingThisIsMeHelp.text)
                                            .accessibilityValue(isSelf ? MeetingText.toggleOn.text : MeetingText.toggleOff.text)
                                        }
                                    }
                                    ForEach(Array(sample.texts.enumerated()), id: \.offset) { _, text in
                                        Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 420)
                }
            }
            HStack {
                Spacer()
                Button(MeetingText.cancel.text, role: .cancel) { store.send(.namingCancelled) }
                    .keyboardShortcut(.cancelAction)
                Button(MeetingText.namingSave.text) { store.send(.namingSaveTapped) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.naming?.samples.isEmpty ?? true)
            }
        }
        .padding(MeetingTheme.spacing)
        .frame(width: 460)
        .background(WindowSharingNone())
    }
}

struct MicrophoneStatusLine: View {
    let status: MicrophoneStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(MeetingMessages.microphoneLine(status), systemImage: "mic")
                .font(.caption)
                .foregroundStyle(.secondary)
            if status.headsetHFP {
                Label(MeetingText.microphoneHFP.text, systemImage: "headphones")
                    .font(.caption)
                    .foregroundStyle(MeetingTheme.toolText)
            }
        }
    }
}

struct NoticeRow<Actions: View>: View {
    let text: String
    let color: Color
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color).accessibilityHidden(true)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            actions()
        }
        .padding(10)
        .background(color.opacity(0.1), in: .rect(cornerRadius: MeetingTheme.radius))
    }
}

struct BannerNotice: View {
    let store: StoreOf<MeetingFeature>
    let banner: MeetingText
    @Environment(\.openGuide) private var openGuide
    @Environment(\.openMeetingList) private var openList

    var body: some View {
        let step = MeetingNextStep.for(banner)
        NoticeRow(text: banner.text, color: MeetingTheme.warning) {
            Button(step.label.text) { perform(step) }
                .buttonStyle(GhostButtonStyle())
            Button(MeetingText.dismiss.text) { store.send(.bannerDismissed) }
                .buttonStyle(.plain)
                .foregroundStyle(MeetingTheme.secondary)
        }
    }

    private func perform(_ step: MeetingNextStep) {
        switch step {
        case .openPrivacySettings: SystemSettings.openPrivacy()
        case .openStorageSettings: SystemSettings.open(SystemSettings.storageURL)
        case let .openGuide(topic): openGuide(topic)
        case .soundCheck: openList()
        case .installModels: break
        }
        store.send(.nextStep(.tapped(step)))
    }
}

enum SystemSettings {
    static let privacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")
    static let storageURL = URL(string: "x-apple.systempreferences:com.apple.settings.Storage")

    @MainActor static func openPrivacy() {
        open(privacyURL)
    }

    @MainActor static func open(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}

public struct MeetingListOpener: Sendable {
    let open: @MainActor @Sendable () -> Void

    public init(_ open: @escaping @MainActor @Sendable () -> Void) {
        self.open = open
    }

    @MainActor public func callAsFunction() { open() }
}

extension EnvironmentValues {
    @Entry public var openMeetingList = MeetingListOpener {}
}

struct TranslatedText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(4)
            .foregroundStyle(MeetingTheme.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct TranslationInstallRow: View {
    let note: MeetingText
    let canInstall: Bool
    let installing: Bool
    let install: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if canInstall, installing {
                Text(MeetingText.translationInstalling.text).font(.caption).foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            } else {
                Text(note.text).font(.caption).foregroundStyle(MeetingTheme.warning)
                if canInstall { Button(MeetingText.translationInstall.text, action: install).controlSize(.small) }
            }
        }
    }
}

private struct TranslationInstallTask: ViewModifier {
    let store: StoreOf<MeetingFeature>
    let host: MeetingFeature.InstallHost

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    store.send(.translation(.installFinished(host, true)))
                } catch is CancellationError {
                    return
                } catch {
                    MeetingFeature.translationLog.error("言語のデータを入れられません: \(String(describing: type(of: error)), privacy: .public)")
                    store.send(.translation(.installFinished(host, false)))
                }
            }
            .onDisappear { store.send(.translation(.installHostClosed(host))) }
    }

    private var configuration: TranslationSession.Configuration? {
        guard let install = store.translation.installing, install.host == host else { return nil }
        let source = Locale.Language(identifier: install.language.code)
        let target = Locale.Language(identifier: install.language.translationTarget.code)
        if #available(macOS 26.4, *) {
            return TranslationSession.Configuration(source: source, target: target, preferredStrategy: .lowLatency)
        }
        return TranslationSession.Configuration(source: source, target: target)
    }
}

extension View {
    func translationInstall(_ store: StoreOf<MeetingFeature>, host: MeetingFeature.InstallHost) -> some View {
        modifier(TranslationInstallTask(store: store, host: host))
    }
}
