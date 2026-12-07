import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI
import TranscriptDomain

/// 一覧の窓。左のサイドバー（録音する・絞り込み・設定）と、日付ごとの会議の一覧
public struct MeetingView: View {
    @Bindable var store: StoreOf<MeetingFeature>
    @Environment(\.controlActiveState) private var activeState
    @FocusState private var searchFocused: Bool

    public init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 0) {
            ListSidebar(store: store, focusSearch: { searchFocused = true })
                .frame(width: 232)
                .background(MeetingTheme.sidebar)
                .overlay(alignment: .trailing) { Rectangle().fill(MeetingTheme.border).frame(width: 1) }
            ListMain(store: store, searchFocused: $searchFocused)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .meetingToast(store, at: .list)
        .selfProfile(store)
        .background(MeetingTheme.background)
        .foregroundStyle(MeetingTheme.text)
        .background(WindowSharingNone())
        .task { store.send(.task) }
        .onChange(of: activeState) { _, active in
            if active == .key { store.send(.translation(.windowActivated)) }
        }
        .translationInstall(store, host: .list)
        .confirmationDialog(
            MeetingText.deleteConfirm.text,
            isPresented: Binding(get: { store.deleteCandidate.map { store.rooms[id: $0] == nil } ?? false }, set: { if !$0 { store.send(.deleteCancelled) } }),
            titleVisibility: .visible
        ) {
            Button(MeetingText.delete.text, role: .destructive) { store.send(.deleteConfirmed) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.deleteCancelled) }
        }
        .confirmationDialog(
            MeetingText.deletePermanentConfirm.text,
            isPresented: Binding(get: { store.deletePermanentCandidate != nil }, set: { if !$0 { store.send(.deletePermanentlyCancelled) } }),
            titleVisibility: .visible
        ) {
            Button(MeetingText.deletePermanent.text, role: .destructive) { store.send(.deletePermanentlyConfirmed) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.deletePermanentlyCancelled) }
        }
        .confirmationDialog(
            MeetingText.discardAudioConfirm.text,
            isPresented: Binding(get: { store.discardAudioCandidate != nil }, set: { if !$0 { store.send(.discardAudioCancelled) } }),
            titleVisibility: .visible
        ) {
            Button(MeetingText.discardAudio.text, role: .destructive) { store.send(.discardAudioConfirmed) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.discardAudioCancelled) }
        }
        .sheet(isPresented: Binding(get: { store.naming.map { store.rooms[id: $0.meetingID] == nil } ?? false }, set: { if !$0 { store.send(.namingCancelled) } })) {
            SpeakerNamingSheet(store: store)
        }
        .sheet(isPresented: Binding(get: { store.candidates?.origin == .list }, set: { if !$0 { store.send(.candidates(.cancelled)) } })) {
            GlossaryCandidatesSheet(store: store)
        }
    }
}

// MARK: - サイドバー

struct ListSidebar: View {
    @Bindable var store: StoreOf<MeetingFeature>
    let focusSearch: () -> Void
    @State private var setupShown = false

    private var tagItems: [MeetingChannelItem] { store.channelItems.filter { $0.channel != .all } }
    private var allCount: Int { store.channelItems.first { $0.channel == .all }?.count ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            recordArea
                .padding(.top, 14)

            VStack(alignment: .leading, spacing: 2) {
                SidebarRow(
                    title: MeetingText.navAllMeetings.text, systemImage: "line.3.horizontal", trailing: "\(allCount)",
                    selected: store.channel == .all && store.search.query.isEmpty
                ) {
                    store.send(.search(.cleared))
                    store.send(.channelSelected(.all))
                }
                SidebarRow(title: MeetingText.navSearch.text, systemImage: "magnifyingglass", trailing: "⌘F", selected: false, action: focusSearch)
            }

            if !tagItems.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MeetingText.navTags.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MeetingTheme.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(tagItems, id: \.channel) { item in
                                SidebarRow(
                                    title: MeetingMessages.channel(item.channel),
                                    prefix: item.channel.tag == nil ? nil : "#",
                                    systemImage: item.channel.tag == nil ? "tray" : nil,
                                    trailing: "\(item.count)",
                                    selected: store.channel == item.channel && store.search.query.isEmpty
                                ) {
                                    store.send(.search(.cleared))
                                    store.send(.channelSelected(item.channel))
                                }
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 10) {
                // 自動検出のオン・オフ（今どちらかを丸の色と切り替えの両方で出す）
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.detection.settings.enabled ? MeetingTheme.success : MeetingTheme.tertiary)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(store.detection.settings.enabled ? MeetingText.detectionStatusOn.text : MeetingText.detectionStatusOff.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Toggle(MeetingText.detectionOnLabel.text, isOn: Binding(
                        get: { store.detection.settings.enabled },
                        set: { store.send(.detection(.enabledToggled($0))) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .tint(MeetingTheme.success)
                }
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .padding(10)
                .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
                .help(MeetingText.detectionEnabled.text)

                SettingsLink {
                    SidebarRowLabel(title: MeetingText.navSettings.text, systemImage: "gearshape", trailing: "⌘,", selected: false)
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder private var recordArea: some View {
        if store.isIdle || store.phase == .starting {
            HStack(spacing: 6) {
                Button {
                    store.send(.startTapped)
                } label: {
                    HStack(spacing: 9) {
                        Circle().fill(MeetingTheme.recording).frame(width: 10, height: 10)
                        Text(store.phase == .starting ? MeetingText.recordStarting.text : MeetingText.navRecord.text)
                            .lineLimit(1)
                        Text("⌘N").font(.system(size: 12, weight: .medium)).opacity(0.65)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandButtonStyle(height: 44))
                .disabled(store.phase == .starting || store.soundCheck.isRunning)
                .help(MeetingText.consentNotice.text)

                Button {
                    setupShown.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14))
                        .frame(width: 40, height: 44)
                        .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(MeetingTheme.textMuted)
                .help(MeetingText.navSetupOptions.text)
                .accessibilityLabel(MeetingText.navSetupOptions.text)
                .popover(isPresented: $setupShown, arrowEdge: .trailing) {
                    SetupPopover(store: store)
                }
            }
        } else {
            SidebarRecordingCard(store: store)
        }
    }
}

/// 録音中のサイドバーの札（経過・会議の窓を開く・止める）
struct SidebarRecordingCard: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(MeetingTheme.recording).frame(width: 9, height: 9)
                    .shadow(color: MeetingTheme.recording.opacity(0.5), radius: 4)
                Text(store.phase == .stopping ? MeetingText.roomStop.text + "…" : MeetingText.recording.text)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MeetingTheme.recordingLabel)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(MeetingDisplay.elapsed(store.recordingStartedAt.map { context.date.timeIntervalSince($0) } ?? 0))
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(MeetingTheme.text)
                }
            }
            HStack(spacing: 6) {
                Button(MeetingText.openRecordingRoom.text) {
                    if let id = store.recordingID { store.send(.openTapped(id)) }
                }
                .buttonStyle(GhostButtonStyle())
                Button {
                    store.send(.stopTapped)
                } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 9)
                        Text(MeetingText.roomStop.text)
                    }
                }
                .buttonStyle(StopButtonStyle())
                .disabled(store.phase == .stopping)
            }
        }
        .padding(12)
        .background(MeetingTheme.recordingBar, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MeetingTheme.recordingBorder))
    }
}

/// 赤い「止める」
struct StopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StopBody(configuration: configuration)
    }

    private struct StopBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(hovering ? MeetingTheme.recordingHover : MeetingTheme.recording, in: .rect(cornerRadius: 8))
                .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}

struct SidebarRow: View {
    let title: String
    var prefix: String?
    var systemImage: String?
    var trailing: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SidebarRowLabel(title: title, prefix: prefix, systemImage: systemImage, trailing: trailing, selected: selected)
        }
        .buttonStyle(.plain)
    }
}

struct SidebarRowLabel: View {
    let title: String
    var prefix: String?
    var systemImage: String?
    var trailing: String?
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 13)).frame(width: 16)
            } else if let prefix {
                Text(prefix).foregroundStyle(MeetingTheme.tertiary).frame(width: 16)
            }
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(.system(size: 12).monospacedDigit()).foregroundStyle(MeetingTheme.tertiary)
            }
        }
        .font(.system(size: 14, weight: selected ? .medium : .regular))
        .foregroundStyle(selected ? MeetingTheme.text : MeetingTheme.textMuted)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(selected ? MeetingTheme.raisedStrong : (hovering ? Color(hex: 0x1A1C20) : Color.clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

/// 録音の設定（会議名・場面・マイク・言語と訳・タグ・音を確かめる）。録音するの横のボタンから開く
struct SetupPopover: View {
    @Bindable var store: StoreOf<MeetingFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(MeetingText.navSetupOptions.text).font(.system(size: 15, weight: .semibold))
                Spacer()
                GuideButton(.meeting)
            }
            TextField(MeetingText.titleLabel.text, text: Binding(get: { store.titleText }, set: { store.send(.title(.setupChanged($0))) }), prompt: Text(MeetingText.titlePlaceholder.text))
                .darkField()
            Picker(MeetingText.sceneLabel.text, selection: $store.scene.sending(\.sceneChanged)) {
                ForEach(MeetingScene.allCases, id: \.self) { scene in
                    Text(MeetingMessages.scene(scene).text).tag(scene)
                }
            }
            .pickerStyle(.segmented)
            Picker(MeetingText.microphoneLabel.text, selection: $store.microphone.sending(\.microphoneChanged)) {
                ForEach(MicrophoneChoice.allCases, id: \.self) { choice in
                    Text(MeetingMessages.microphone(choice).text).tag(choice)
                }
            }
            .help(MeetingText.microphoneHint.text)
            translationSetup
            TagInput(store: store).zIndex(1)
            Divider().overlay(MeetingTheme.border)
            SoundCheckSection(store: store)
            Text(MeetingText.consentNotice.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 400)
        .background(MeetingTheme.background)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var translationSetup: some View {
        HStack(spacing: 12) {
            Picker(MeetingText.languageLabel.text, selection: Binding(get: { store.translation.language }, set: { store.send(.translation(.languageChanged($0))) })) {
                ForEach(MeetingLanguage.allCases, id: \.self) { language in
                    Text(MeetingMessages.language(language).text).tag(language)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Toggle(MeetingText.translateToggle.text, isOn: Binding(get: { store.translation.enabled }, set: { store.send(.translation(.toggled($0))) }))
        }
        if store.translation.enabled {
            Text(MeetingText.translateHint.text).font(.caption).foregroundStyle(MeetingTheme.secondary)
            if let readiness = store.translation.readiness, let note = MeetingMessages.translationReadiness(readiness) {
                TranslationInstallRow(note: note, canInstall: readiness == .needsDownload, installing: store.translation.installing != nil) {
                    store.send(.translation(.installTapped(store.translation.language, .list)))
                }
            }
        }
    }
}

// MARK: - 一覧

struct ListMain: View {
    let store: StoreOf<MeetingFeature>
    var searchFocused: FocusState<Bool>.Binding

    private var heading: String {
        store.search.query.isEmpty
            ? (store.channel == .all ? MeetingText.navAllMeetings.text : MeetingMessages.channel(store.channel))
            : MeetingText.searchResults.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListNotices(store: store)
            HStack(spacing: 16) {
                Text(heading)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                if store.search.searching { ProgressView().controlSize(.small) }
                Spacer(minLength: 12)
                ListSearchField(store: store, focused: searchFocused)
            }
            .padding(.horizontal, 40)
            .padding(.top, 26)
            .padding(.bottom, 18)

            if store.search.query.isEmpty {
                MeetingGroupsList(store: store)
            } else {
                MeetingSearchResults(store: store)
            }
        }
    }
}

struct ListSearchField: View {
    let store: StoreOf<MeetingFeature>
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(MeetingTheme.tertiary)
            TextField(MeetingText.searchPlaceholder.text, text: Binding(get: { store.search.text }, set: { store.send(.search(.textChanged($0))) }))
                .textFieldStyle(.plain)
                .focused(focused)
                .background {
                    Button(MeetingText.searchFocus.text) { focused.wrappedValue = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            if !store.search.query.isEmpty {
                Menu {
                    Picker(MeetingText.searchTag.text, selection: Binding(get: { store.search.tag }, set: { store.send(.search(.tagChanged($0))) })) {
                        Text(MeetingText.searchTagAll.text).tag(String?.none)
                        ForEach(store.availableTags, id: \.self) { tag in Text(tag).tag(String?.some(tag)) }
                    }
                    Picker(MeetingText.searchPeriod.text, selection: Binding(get: { store.search.period }, set: { store.send(.search(.periodChanged($0))) })) {
                        ForEach(SearchPeriod.allCases, id: \.self) { period in Text(MeetingMessages.searchPeriod(period).text).tag(period) }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(MeetingText.searchPeriod.text)
                Button(MeetingText.searchClear.text, systemImage: "xmark.circle.fill") { store.send(.search(.cleared)) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(MeetingTheme.tertiary)
                    .help(MeetingText.searchClear.text)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(width: 300, height: 36)
        .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused.wrappedValue ? MeetingTheme.accent : MeetingTheme.borderStrong))
    }
}

/// 一覧の上の知らせ（失敗・モデル・確定できなかった録音）
struct ListNotices: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        let any = store.banner != nil || !store.ready.isEmpty || !store.modelsReady || !store.unfinished.isEmpty
        if any {
            VStack(alignment: .leading, spacing: 8) {
                if let banner = store.banner {
                    BannerNotice(store: store, banner: banner)
                }
                ForEach(store.ready) { notice in
                    NoticeRow(text: MeetingDisplay.ready(notice, meetings: store.meetings), color: notice.kind.needsCare ? MeetingTheme.warning : MeetingTheme.success) {
                        Button(MeetingText.readyOpen.text) { store.send(.openTapped(notice.meetingID)) }
                            .buttonStyle(GhostButtonStyle())
                        Button(MeetingText.dismiss.text) { store.send(.readyDismissed(notice.meetingID)) }
                            .buttonStyle(.plain)
                            .foregroundStyle(MeetingTheme.secondary)
                    }
                }
                if !store.modelsReady {
                    NoticeRow(text: MeetingText.modelsMissing.text, color: MeetingTheme.warning) {
                        if let install = store.modelInstall {
                            Text(MeetingText.modelsInstalling.text).font(.caption)
                            ProgressView(value: install.fraction).frame(width: 80)
                        } else {
                            Button(MeetingText.installModels.text) { store.send(.installModelsTapped) }
                                .buttonStyle(GhostButtonStyle())
                        }
                    }
                }
                if !store.unfinished.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(MeetingText.unfinishedNotice.text).font(.callout.weight(.semibold))
                        ForEach(store.unfinished) { meeting in
                            HStack {
                                Text(meeting.displayTitle()).font(.callout)
                                if let expires = store.audioExpiring[meeting.id] {
                                    Text("\(MeetingText.audioExpires.text) \(expires.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(MeetingTheme.secondary)
                                }
                                Spacer()
                                Button(MeetingText.refinalize.text) { store.send(.refinalizeTapped(meeting.id)) }
                                    .buttonStyle(GhostButtonStyle())
                                Rectangle().fill(MeetingTheme.separator).frame(width: 1, height: 20).accessibilityHidden(true)
                                Button(MeetingText.discardAudio.text, systemImage: "trash", role: .destructive) { store.send(.discardAudioTapped(meeting.id)) }
                                    .buttonStyle(DangerButtonStyle(size: nil))
                            }
                        }
                    }
                    .padding(12)
                    .background(MeetingTheme.warning.opacity(0.1), in: .rect(cornerRadius: MeetingTheme.radius))
                }
            }
            .padding(.horizontal, 40)
            .padding(.top, 20)
        }
    }
}

struct MeetingGroupsList: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        TimelineView(.everyMinute) { context in
            let groups = MeetingDisplay.groups(store.listedMeetings, now: context.date)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if groups.isEmpty {
                        Text(MeetingText.meetingsEmpty.text)
                            .foregroundStyle(MeetingTheme.secondary)
                            .padding(.top, 8)
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(MeetingTheme.tertiary)
                                .padding(.horizontal, 14)
                                .padding(.bottom, 6)
                            ForEach(group.meetings) { meeting in
                                MeetingRow(store: store, meeting: meeting, now: context.date)
                            }
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 32)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

struct MeetingRow: View {
    let store: StoreOf<MeetingFeature>
    let meeting: MeetingSummary
    let now: Date
    @State private var hovering = false

    private var recording: Bool { meeting.id == store.liveRoomID }

    var body: some View {
        HStack(spacing: 14) {
            Button {
                store.send(.openTapped(meeting.id))
            } label: {
                HStack(spacing: 14) {
                    Text(MeetingDisplay.appBadge(meeting.meta))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MeetingTheme.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 40, height: 36)
                        .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MeetingTheme.borderStrong))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(meeting.displayTitle())
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(MeetingTheme.text)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(meta)
                            ForEach(meeting.meta.setup.tags, id: \.self) { tag in
                                Text("# \(tag)")
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 1)
                                    .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 5))
                                    .foregroundStyle(MeetingTheme.textMuted)
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(MeetingTheme.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(MeetingText.detailOpen.text)

            status
            if canFindCandidates {
                Button(MeetingText.candidates.text, systemImage: "text.badge.checkmark") { store.send(.candidates(.opened(meeting.id, origin: .list))) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.system(size: 13))
                    .foregroundStyle(MeetingTheme.accent)
                    .help(MeetingText.candidatesHelp.text)
                    .accessibilityLabel(MeetingDisplay.rowAction(.candidates, title: meeting.displayTitle()))
            }
            if hovering { actions }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .background(hovering ? MeetingTheme.hover : Color.clear, in: .rect(cornerRadius: 10))
        .onHover { hovering = $0 }
        .contextMenu { menuActions }
        .accessibilityActions { menuActions }
    }

    private var canFindCandidates: Bool {
        MeetingDisplay.canFindCandidates(meeting, progress: store.finalize[meeting.id], recordingID: store.recordingID)
    }

    private var meta: String {
        [MeetingDisplay.rowTime(meeting.meta.startedAt, now: now), MeetingDisplay.duration(meeting.meta)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    @ViewBuilder private var status: some View {
        let progress = store.finalize[meeting.id]
        let state = progress?.state ?? meeting.meta.finalize
        if recording {
            HStack(spacing: 7) {
                Circle().fill(MeetingTheme.recording).frame(width: 7, height: 7)
                Text(MeetingText.recording.text)
            }
            .font(.system(size: 12))
            .foregroundStyle(MeetingTheme.recordingLabel)
        } else if state == .done {
            Text(MeetingText.rowTranscribed.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
        } else {
            let line = MeetingDisplay.finalizeLine(
                state: meeting.meta.finalize, progress: progress, hasAudio: meeting.hasAudio,
                audioSeconds: WaitEstimate.audioSeconds(meeting.meta),
                othersWaiting: WaitEstimate.othersWaiting(store.meetings, excluding: meeting.id)
            )
            let failed = line.failure != nil
            HStack(spacing: 7) {
                Circle().fill(failed ? MeetingTheme.warning : MeetingTheme.accent).frame(width: 7, height: 7)
                Text(([line.status.text] + [line.failure?.text, line.step?.text, line.estimate].compactMap { $0 }).joined(separator: " · "))
                    .lineLimit(1)
                if let fraction = line.fraction {
                    ProgressView(value: fraction).frame(width: 50).tint(MeetingTheme.accent)
                }
                if MeetingDisplay.canRefinalize(meeting, progress: progress, recordingID: store.recordingID) {
                    Button(MeetingText.refinalize.text, systemImage: "arrow.clockwise") { store.send(.refinalizeTapped(meeting.id)) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(MeetingText.refinalize.text)
                        .accessibilityLabel(MeetingDisplay.rowAction(.refinalize, title: meeting.displayTitle()))
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(failed ? MeetingTheme.warning : MeetingTheme.accent)
        }
    }

    /// マウスを乗せた行の道具（右クリックの中身と同じ。消すのは赤で線の右に離す）
    private var actions: some View {
        let title = meeting.displayTitle()
        return HoverToolbar {
            Button(MeetingText.detailOpen.text, systemImage: "arrow.up.forward.app") { store.send(.openTapped(meeting.id)) }
                .buttonStyle(ToolButtonStyle())
                .help(MeetingText.detailOpen.text)
                .accessibilityLabel(MeetingDisplay.rowAction(.detailOpen, title: title))
            if MeetingDisplay.canName(meeting, progress: store.finalize[meeting.id], recordingID: store.recordingID) {
                Button(MeetingText.naming.text, systemImage: "person.text.rectangle") { store.send(.namingTapped(meeting.id)) }
                    .buttonStyle(ToolButtonStyle())
                    .help(MeetingText.naming.text)
                    .accessibilityLabel(MeetingDisplay.rowAction(.naming, title: title))
            }
            ToolSeparator()
            Button(MeetingText.delete.text, systemImage: "trash") { store.send(.deleteTapped(meeting.id)) }
                .buttonStyle(DangerButtonStyle(bordered: false, size: 28))
                .disabled(meeting.id == store.recordingID)
                .help(MeetingText.deleteHelp.text)
                .accessibilityLabel(MeetingDisplay.rowAction(.delete, title: title))
        }
    }

    @ViewBuilder private var menuActions: some View {
        Button(MeetingText.detailOpen.text) { store.send(.openTapped(meeting.id)) }
        if MeetingDisplay.canRefinalize(meeting, progress: store.finalize[meeting.id], recordingID: store.recordingID) {
            Button(MeetingText.refinalize.text) { store.send(.refinalizeTapped(meeting.id)) }
        }
        if MeetingDisplay.canName(meeting, progress: store.finalize[meeting.id], recordingID: store.recordingID) {
            Button(MeetingText.naming.text) { store.send(.namingTapped(meeting.id)) }
        }
        if canFindCandidates {
            Button(MeetingText.candidates.text) { store.send(.candidates(.opened(meeting.id, origin: .list))) }
        }
        Divider()
        Button(MeetingText.delete.text, role: .destructive) { store.send(.deleteTapped(meeting.id)) }
            .disabled(meeting.id == store.recordingID)
    }
}
