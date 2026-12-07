import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
import TranscriptDomain

@Reducer
public struct MeetingFeature: Sendable {
    public struct WindowID: Codable, Hashable, Sendable {
        public var meetingID: String

        public init(meetingID: String) {
            self.meetingID = meetingID
        }
    }

    private static let log = AppLog.logger("MeetingFeature")

    /// 話者に名前を付ける欄。自分（マイク）の欄は出さない（自分の名前は設定の「自分」で全部の会議に共通）。
    /// 対面・会議室の話者には「これは自分」を出す（1 つの会議で自分は 1 人）
    public struct Naming: Equatable, Sendable {
        public var meetingID: String
        public var samples: [SpeakerSample]
        public var drafts: [SpeakerLabel: String]
        /// 欄に出さない話者の今の名前（前に会議ごとに付けた自分の名前など）。保存しても消さない
        public var base: SpeakerNames

        public init(meetingID: String, samples: [SpeakerSample], drafts: [SpeakerLabel: String], base: SpeakerNames = SpeakerNames()) {
            self.meetingID = meetingID
            self.samples = samples.filter { $0.label.channel != .me }
            self.drafts = drafts
            self.base = base
        }

        /// 「これは自分」の話者
        public var selfLabel: SpeakerLabel? {
            samples.first { VoiceSelfNaming.isTarget($0.label.channel) && VoiceSelfNaming.isSelf(drafts[$0.label]) }?.label
        }

        public var names: SpeakerNames {
            var names = base
            for sample in samples { names.set(sample.label, drafts[sample.label] ?? "") }
            // 設定の名前と同じ名前を対面の話者に打ったときも、自分の印にする（声を覚えるため）
            if let selfName = base.selfName.flatMap(SpeakerNames.normalize), selfLabel == nil,
               let typed = samples.first(where: { VoiceSelfNaming.isTarget($0.label.channel) && drafts[$0.label].flatMap(SpeakerNames.normalize) == selfName }) {
                names.markSelf(typed.label)
            }
            return names
        }

        /// 「これは自分」を押した（もう一度押すと外す）。ほかの話者に付いていた自分の印は外す
        public mutating func toggleSelf(_ label: SpeakerLabel) {
            guard VoiceSelfNaming.isTarget(label.channel) else { return }
            if selfLabel == label {
                drafts[label] = ""
                return
            }
            for sample in samples where VoiceSelfNaming.isSelf(drafts[sample.label]) { drafts[sample.label] = "" }
            drafts[label] = VoiceSelfNaming.name
        }
    }

    public struct Room: Equatable, Sendable, Identifiable {
        public var id: String
        public var data: MeetingDetailData?
        public var highlighted: [Int] = []
        public var pendingLine: ChatRef?
        public var chat: ChatPanel
        public var showsTranslation: Bool
        public var translation = DetailTranslation()
        public var lineDraft: LineDraft?
        public var merge: MergeDraft?

        public init(id: String, pendingLine: ChatRef? = nil, chat: ChatPanel = ChatPanel()) {
            self.id = id
            self.pendingLine = pendingLine
            self.chat = chat
            showsTranslation = false
        }

        public init(
            data: MeetingDetailData, highlighted: [Int] = [], chat: ChatPanel = ChatPanel(), showsTranslation: Bool? = nil
        ) {
            id = data.meetingID
            self.data = data
            self.highlighted = highlighted
            self.chat = chat
            self.showsTranslation = showsTranslation ?? data.translates
        }
    }

    public enum RoomAction: Sendable {
        case refTapped(Int)
        case highlightExpired([Int])
        case transcript(TranscriptEditAction)
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case starting
        case recording(MeetingMeta)
        case stopping
    }

    @ObservableState
    public struct State: Equatable {
        public var scene: MeetingScene = .web
        public var tags: [String] = []
        public var microphone: MicrophoneChoice = .auto
        public var titleText = ""
        public var customTags: [String] = []
        public var newTagText = ""
        public var translation = TranslationState()
        public var detection = MeetingDetection()
        public var nextMeetingApp: MeetingApp?

        public var phase: Phase = .idle
        public var utterances: IdentifiedArrayOf<Utterance> = []
        public var partials: [Channel: String] = [:]
        public var levels: [AudioTrack: Float] = [:]
        public var levelTrail = LevelTrail()
        public var floating = FloatingState()
        public var hotkeys = HotkeyState()
        public var microphoneStatus: MicrophoneStatus?
        public var banner: MeetingText?
        public var askContinue: RecordingWatchdog.Reason?
        public var remoteSilent: RemoteSilenceCause?
        public var microphoneSilent = false
        public var lagging = 0
        public var health = RecordingHealth.good
        public var soundCheck = SoundCheckState.idle

        public var meetings: [MeetingSummary] = []
        public var finalize: [String: FinalizeProgress] = [:]
        public var unfinished: [MeetingSummary] = []
        public var audioExpiring: [String: Date] = [:]
        public var modelsReady = true
        public var modelInstall: ModelInstallProgress?
        public var naming: Naming?
        public var candidates: CandidatesSheet?
        public var ready: [ReadyNotice] = []
        public var deleteCandidate: String?
        public var deletePermanentCandidate: String?
        public var channel: MeetingChannel = .all
        public var titleFilter = ""
        public var setupExpanded = true
        public var askCollapsed = false
        public var discardAudioCandidate: String?
        public var rooms: IdentifiedArrayOf<Room> = []
        public var windowRequests: [String] = []
        public var liveMeetingID: String?
        public var glossary = GlossaryFeature.State()
        public var voice = VoiceFeature.State()
        /// 自分の名前とアイコン（設定の「自分」）
        public var profile = ProfileFeature.State()
        public var search = Search()
        public var liveChat = ChatPanel()
        /// 録音中の Ask の根拠として光らせている行
        public var liveHighlighted: [Int] = []
        public var liveChatMeetingID: String?
        public var chatRequests = 0
        public var hasLoaded = false
        /// 窓の下の短い知らせ
        public var toast: MeetingToast?
        var toastSerial = 0

        public init() {}

        public var isRecording: Bool {
            if case .recording = phase { return true }
            return false
        }

        public var isIdle: Bool { phase == .idle }

        public var recordingID: String? {
            if case let .recording(meta) = phase { return meta.id }
            return nil
        }

        public var liveRoomID: String? {
            switch phase {
            case let .recording(meta): meta.id
            case .stopping: liveMeetingID
            case .idle, .starting: nil
            }
        }

        public func showsLive(_ id: String) -> Bool { liveRoomID == id }

        public var liveLines: [NumberedLine] { LineNumbering.inOrder(Array(utterances)) }
        public var setup: MeetingSetup {
            MeetingSetup(
                scene: scene, tags: tags, microphone: microphone, language: translation.language, translate: translation.enabled,
                app: MeetingApp.allCases.first { detection.active.contains($0) }
            )
        }

        public var tagSuggestions: [String] {
            MeetingTags.suggestions(newTagText, available: availableTags, selected: tags)
        }

        public var creatableTag: String? { MeetingTags.creatable(newTagText, available: availableTags) }

        public var availableTags: [String] { MeetingTags.available(custom: customTags) }

        public var channelItems: [MeetingChannelItem] { MeetingChannels.items(meetings) }
        public var listedMeetings: [MeetingSummary] { MeetingChannels.listed(meetings, channel: channel, title: titleFilter) }
    }

    public enum Action: Sendable {
        case task
        case tagsLoaded(custom: [String])
        case preferencesLoaded(MeetingPreferences)
        case meetingsLoaded([MeetingSummary])
        case unfinishedLoaded([MeetingSummary])
        case retentionApplied(AudioRetentionReport)
        case modelsChecked(Bool)
        case installModelsTapped
        case modelInstallUpdated(ModelInstallProgress)
        case finalizeUpdated(FinalizeProgress)

        case sceneChanged(MeetingScene)
        case tagToggled(String)
        case newTagChanged(String)
        case tagPicked(String)
        case newTagSubmitted
        case tagAdded(name: String, custom: [String])
        case tagAddFailed
        case microphoneChanged(MicrophoneChoice)
        case startTapped
        case startFailed(StartFailure?)
        case event(MeetingEvent)
        case streamEnded
        case stopTapped
        case continueTapped

        case askCollapseToggled
        case channelSelected(MeetingChannel)
        case titleFilterChanged(String)
        case setupExpandedChanged(Bool)

        case deleteTapped(String)
        case deleteCancelled
        case deleteConfirmed
        case deleted(title: String, permanently: Bool)
        case deleteFailed
        case deleteNeedsPermanent(String)
        case deletePermanentlyConfirmed
        case deletePermanentlyCancelled
        case discardAudioFailed
        case refinalizeTapped(String)
        case discardAudioTapped(String)
        case discardAudioCancelled
        case discardAudioConfirmed
        case bannerDismissed

        case namingTapped(String)
        case namingLoaded(id: String, utterances: [Utterance])
        case nameEdited(SpeakerLabel, String)
        case namingSaveTapped
        case namingSelfToggled(SpeakerLabel)
        case namingCancelled
        case namingSaved
        case namingFailed
        /// 声で自動に付けた「自分」を外す
        case notSelfTapped(String)
        case notSelfSaved(String)
        case readyDismissed(String)

        case openTapped(String)
        case roomOpened(String)
        case roomClosed(String)
        case windowsOpened([String])
        case room(String, RoomAction)
        case detailLoaded(MeetingDetailData)

        case glossary(GlossaryFeature.Action)
        case voice(VoiceFeature.Action)
        case profile(ProfileFeature.Action)
        case search(SearchAction)
        case chat(ChatAction)
        case translation(TranslationAction)
        case detection(DetectionAction)
        case floating(FloatingAction)
        case soundCheck(SoundCheckAction)
        case hotkey(HotkeyAction)
        case title(TitleAction)
        case nextStep(NextStepAction)
        case quickOpen(QuickOpenAction)
        case candidates(CandidatesAction)
        case toast(ToastAction)
    }

    enum CancelID: Hashable { case recording, finalize, models, search, room(String), roomHighlight(String), roomTranslation(String), liveHighlight, detection, endedStop }

    @Dependency(\.meeting) var meeting
    @Dependency(\.continuousClock) var clock
    @Dependency(\.date) var date

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.glossary, action: \.glossary) {
            GlossaryFeature()
        }
        Scope(state: \.voice, action: \.voice) {
            VoiceFeature()
        }
        Scope(state: \.profile, action: \.profile) {
            ProfileFeature()
        }
        Reduce { state, action in
            switch action {
            case .task:
                guard !state.hasLoaded else { return .none }
                state.hasLoaded = true
                return .merge(
                    reload(),
                    .run { [meeting] send in
                        await send(.tagsLoaded(custom: await meeting.customTags()))
                        await send(.preferencesLoaded(await meeting.preferences()))
                        await send(.retentionApplied(await meeting.audioRetention()))
                        await send(.unfinishedLoaded(await meeting.unfinished()))
                        await send(.meetingsLoaded(await meeting.meetings()))
                        await send(.modelsChecked(await meeting.modelsReady()))
                    },
                    .run { [meeting] send in
                        for await progress in await meeting.finalizeUpdates() {
                            await send(.finalizeUpdated(progress))
                        }
                    }
                    .cancellable(id: CancelID.finalize, cancelInFlight: true)
                )

            case let .tagsLoaded(custom):
                state.customTags = custom
                let available = Set(state.availableTags)
                state.tags = state.tags.filter(available.contains)
                return .none

            case let .preferencesLoaded(preferences):
                state.hotkeys.settings = preferences.hotkeys
                state.floating.whileRecording = preferences.floatingWhileRecording
                let watch = applyDetection(preferences.detection, &state)
                guard state.isIdle else { return watch }
                state.microphone = preferences.microphone
                state.translation.language = preferences.language
                state.translation.enabled = preferences.translate
                return .merge(watch, checkTranslation(state))

            case let .meetingsLoaded(meetings):
                state.meetings = meetings
                state.channel = MeetingChannels.settle(state.channel, in: meetings)
                let ids = Set(meetings.map(\.id))
                state.ready = ReadyNotices.kept(state.ready, existing: ids)
                state.search.results.removeAll { !ids.contains($0.meetingID) }
                return .none

            case let .unfinishedLoaded(meetings):
                state.unfinished = meetings
                return .none

            case let .retentionApplied(report):
                state.audioExpiring = report.expiring
                guard !report.deleted.isEmpty else { return .none }
                state.banner = .audioExpired
                return reload()

            case let .modelsChecked(ready):
                state.modelsReady = ready
                return .none

            case .installModelsTapped:
                guard state.modelInstall == nil else { return .none }
                state.modelInstall = .downloading(model: 1, models: 1, done: 0, total: 0)
                return .run { [meeting] send in
                    for await progress in await meeting.installModels() {
                        await send(.modelInstallUpdated(progress))
                    }
                }
                .cancellable(id: CancelID.models, cancelInFlight: true)

            case let .modelInstallUpdated(progress):
                switch progress {
                case .downloading:
                    state.modelInstall = progress
                case .finished:
                    state.modelInstall = nil
                    state.modelsReady = true
                case let .failed(failure):
                    state.modelInstall = nil
                    state.banner = MeetingMessages.modelInstallFailure(failure)
                }
                return .none

            case let .finalizeUpdated(progress):
                state.finalize[progress.meetingID] = progress
                switch progress.state {
                case .done, .failed:
                    state.unfinished.removeAll { $0.id == progress.meetingID && progress.state == .done }
                    if case .failed = progress.state {
                        state.ready = ReadyNotices.adding(
                            state.ready, ReadyNotice(meetingID: progress.meetingID, kind: .finalizeFailed), isOpen: state.rooms[id: progress.meetingID] != nil
                        )
                    }
                    guard state.rooms[id: progress.meetingID] != nil, !state.showsLive(progress.meetingID) else { return reload() }
                    return .merge(reload(), loadRoom(progress.meetingID))
                case .pending, .running:
                    return .none
                }

            case let .sceneChanged(scene):
                guard state.isIdle else { return .none }
                state.scene = scene
                return .none

            case let .tagToggled(tag):
                guard state.isIdle, state.availableTags.contains(tag) else { return .none }
                state.tags = MeetingTags.toggled(state.tags, tag)
                return .none

            case let .tagPicked(tag):
                guard state.isIdle, state.availableTags.contains(tag) else { return .none }
                if !state.tags.contains(tag) { state.tags.append(tag) }
                state.newTagText = ""
                return .none

            case let .newTagChanged(text):
                state.newTagText = text
                return .none

            case .newTagSubmitted:
                guard state.isIdle, let name = MeetingTags.normalize(state.newTagText) else { return .none }
                if state.availableTags.contains(name) {
                    state.newTagText = ""
                    if !state.tags.contains(name) { state.tags.append(name) }
                    return .none
                }
                return .run { [meeting] send in
                    do {
                        await send(.tagAdded(name: name, custom: try await meeting.addTag(name)))
                    } catch {
                        Self.log.error("タグを作れません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.tagAddFailed)
                    }
                }

            case let .tagAdded(name, custom):
                state.customTags = custom
                state.newTagText = ""
                if state.isIdle, !state.tags.contains(name) { state.tags.append(name) }
                return .none

            case .tagAddFailed:
                state.banner = .tagAddFailed
                return .none

            case let .microphoneChanged(choice):
                guard state.isIdle else { return .none }
                state.microphone = choice
                return .none

            case .startTapped:
                guard state.isIdle, !state.soundCheck.isRunning else { return .none }
                state.phase = .starting
                state.floating.dismissed = false
                state.floating.summoned = false
                state.detection.settle(busy: true)
                state.banner = nil
                var setup = state.setup
                if let app = state.nextMeetingApp { setup.app = app }
                state.nextMeetingApp = nil
                return .run { [meeting, setup] send in
                    do {
                        let events = try await meeting.start(setup)
                        for await event in events {
                            await send(.event(event))
                        }
                        await send(.streamEnded)
                    } catch is CancellationError {
                        return
                    } catch let failure as StartFailure {
                        await send(.startFailed(failure))
                    } catch {
                        Self.log.error("録音を始められません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.startFailed(nil))
                    }
                }
                .cancellable(id: CancelID.recording, cancelInFlight: true)

            case let .startFailed(failure):
                state.phase = .idle
                state.banner = MeetingMessages.start(failure)
                return endRecordingWatch(&state)

            case let .event(event):
                return handle(event, &state)

            case .streamEnded:
                if !state.isIdle { state.phase = .idle }
                let watch = endRecordingWatch(&state)
                guard state.nextMeetingApp != nil else { return .merge(reload(), loadLiveRoom(state), watch) }
                Self.log.info("次の会議の録音を始めます")
                return .merge(reload(), loadLiveRoom(state), watch, .send(.startTapped))

            case .stopTapped:
                guard state.isRecording else { return .none }
                state.phase = .stopping
                state.askContinue = nil
                return .run { [meeting] _ in await meeting.stop() }

            case .continueTapped:
                state.askContinue = nil
                return .run { [meeting] _ in await meeting.continueRecording() }

            case .askCollapseToggled:
                state.askCollapsed.toggle()
                return .none

            case let .channelSelected(channel):
                state.channel = MeetingChannels.settle(channel, in: state.meetings)
                return .none

            case let .titleFilterChanged(text):
                state.titleFilter = text
                return .none

            case let .setupExpandedChanged(expanded):
                state.setupExpanded = expanded
                return .none

            case let .deleteTapped(id):
                state.deleteCandidate = id
                return .none

            case .deleteCancelled:
                state.deleteCandidate = nil
                return .none

            case .deleteConfirmed:
                guard let id = state.deleteCandidate else { return .none }
                state.deleteCandidate = nil
                let title = state.meetings.first { $0.id == id }?.displayTitle() ?? ""
                let close = closeRoom(id, &state)
                let delete: Effect<Action> = .run { [meeting] send in
                    do {
                        try await meeting.delete(id)
                        await send(.deleted(title: title, permanently: false))
                    } catch MeetingDeleteRefusal.trashUnavailable {
                        await send(.deleteNeedsPermanent(id))
                    } catch {
                        Self.log.error("会議を消せません")
                        await send(.deleteFailed)
                    }
                }
                return .merge(close, delete)

            case let .deleteNeedsPermanent(id):
                state.deletePermanentCandidate = id
                return .none

            case .deletePermanentlyCancelled:
                state.deletePermanentCandidate = nil
                return .none

            case .deletePermanentlyConfirmed:
                guard let id = state.deletePermanentCandidate else { return .none }
                state.deletePermanentCandidate = nil
                let title = state.meetings.first { $0.id == id }?.displayTitle() ?? ""
                return .run { [meeting] send in
                    do {
                        try await meeting.deletePermanently(id)
                        await send(.deleted(title: title, permanently: true))
                    } catch {
                        Self.log.error("会議を消せません")
                        await send(.deleteFailed)
                    }
                }

            case let .deleted(title, permanently):
                Self.showToast(permanently ? .deletedPermanently(title) : .trashed(title), at: .list, &state)
                return reload()

            case .deleteFailed:
                state.banner = .deleteFailed
                return .none

            case .discardAudioFailed:
                state.banner = .discardAudioFailed
                return .none

            case let .refinalizeTapped(id):
                state.unfinished.removeAll { $0.id == id }
                state.audioExpiring[id] = nil
                return .run { [meeting] _ in await meeting.refinalize(id) }

            case let .discardAudioTapped(id):
                state.discardAudioCandidate = id
                return .none

            case .discardAudioCancelled:
                state.discardAudioCandidate = nil
                return .none

            case .discardAudioConfirmed:
                guard let id = state.discardAudioCandidate else { return .none }
                state.discardAudioCandidate = nil
                state.unfinished.removeAll { $0.id == id }
                state.audioExpiring[id] = nil
                return .run { [meeting] send in
                    do {
                        try await meeting.discardAudio(id)
                    } catch {
                        Self.log.error("音声を消せません")
                        await send(.discardAudioFailed)
                    }
                    await send(.meetingsLoaded(await meeting.meetings()))
                }

            case .bannerDismissed:
                state.banner = nil
                return .none

            case let .namingTapped(id):
                guard id != state.recordingID else { return .none }
                return .run { [meeting] send in
                    await send(.namingLoaded(id: id, utterances: await meeting.transcript(id)))
                }

            case let .namingLoaded(id, utterances):
                var current = state.meetings.first { $0.id == id }?.meta.speakerNames ?? SpeakerNames()
                current.selfName = state.profile.savedName
                let kept = SpeakerNames(current.names.filter { $0.key.channel == .me }, selfName: current.selfName)
                state.naming = Naming(meetingID: id, samples: SpeakerNames.samples(utterances), drafts: current.names, base: kept)
                return .none

            case let .nameEdited(label, text):
                state.naming?.drafts[label] = text
                return .none

            case let .namingSelfToggled(label):
                state.naming?.toggleSelf(label)
                return .none

            case .namingSaveTapped:
                guard let naming = state.naming else { return .none }
                let names = naming.names
                return .run { [meeting] send in
                    do {
                        try await meeting.setSpeakerNames(naming.meetingID, names)
                        await send(.namingSaved)
                    } catch {
                        Self.log.error("話者の名前を保存できません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.namingFailed)
                    }
                }

            case .namingCancelled:
                state.naming = nil
                return .none

            case .namingSaved:
                let named = state.naming?.meetingID
                state.naming = nil
                guard let named, state.rooms[id: named] != nil else { return reload() }
                return .merge(reload(), loadRoom(named))

            case let .readyDismissed(id):
                state.ready = ReadyNotices.opened(state.ready, id)
                return .none

            case let .notSelfTapped(id):
                guard id != state.recordingID, let meta = state.meetings.first(where: { $0.id == id })?.meta, let label = meta.automaticSelf else {
                    return .none
                }
                var names = meta.speakerNames
                names.set(label, "")
                return .run { [meeting, names] send in
                    do {
                        try await meeting.setSpeakerNames(id, names)
                        await send(.notSelfSaved(id))
                    } catch {
                        Self.log.error("「自分」を外せません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.namingFailed)
                    }
                }

            case let .notSelfSaved(id):
                Self.showToast(.notSelf, at: .room(id), &state)
                guard state.rooms[id: id] != nil else { return reload() }
                return .merge(reload(), loadRoom(id))

            case .namingFailed:
                state.naming = nil
                state.banner = .namingFailed
                return .none

            case let .search(action):
                return search(action, &state)

            case let .chat(action):
                return chat(action, &state)

            case let .translation(action):
                return translation(action, &state)

            case let .detection(action):
                return detection(action, &state)

            case let .floating(action):
                return floating(action, &state)
            case let .soundCheck(action):
                return soundCheck(action, &state)

            case let .hotkey(action):
                return hotkey(action, &state)

            case let .title(action):
                return title(action, &state)

            case let .candidates(action):
                return candidates(action, &state)

            case let .nextStep(action):
                return nextStep(action, &state)

            case let .quickOpen(action):
                return quickOpen(action, &state)

            case let .toast(action):
                return toast(action, &state)

            default:
                return rooms(action, &state)
            }
        }
    }

    private func rooms(_ action: Action, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .openTapped(id):
            state.ready = ReadyNotices.opened(state.ready, id)
            return open(id, ref: nil, &state)

        case let .roomOpened(id):
            guard state.rooms[id: id] == nil else { return .none }
            state.rooms.append(Room(id: id))
            return state.showsLive(id) ? .none : loadRoom(id)

        case let .windowsOpened(ids):
            state.windowRequests.removeAll { ids.contains($0) }
            return .none

        case let .roomClosed(id):
            return closeRoom(id, &state)

        case let .room(id, action):
            guard state.rooms[id: id] != nil else { return .none }
            return room(id, action, &state)

        case let .detailLoaded(data):
            return roomLoaded(data, &state)

        case .glossary(.saved), .glossary(.changed):
            return .merge(state.rooms.ids.map(loadRoom))

        case .profile(.delegate(.nameChanged)):
            return .merge([reload()] + state.rooms.ids.map(loadRoom))

        default:
            return .none
        }
    }

    private func roomLoaded(_ data: MeetingDetailData, _ state: inout State) -> Effect<Action> {
        let id = data.meetingID
        guard let room = state.rooms[id: id] else { return .none }
        if room.data == nil {
            var loaded = Room(data: data, chat: room.chat)
            if id == state.liveChatMeetingID, loaded.chat.pending == nil { loaded.chat.pending = state.liveChat.pending }
            loaded.pendingLine = room.pendingLine
            state.rooms[id: id] = loaded
        } else {
            state.rooms[id: id]?.data = data
            if room.highlighted.contains(where: { line in !data.lines.contains(where: { $0.number == line }) }) { state.rooms[id: id]?.highlighted = [] }
        }
        if let pending = state.rooms[id: id]?.pendingLine {
            state.rooms[id: id]?.pendingLine = nil
            if let line = pending.line(in: data.lines, basis: data.chatBasis) { state.rooms[id: id]?.highlighted = [line] }
        }
        return translateRoomIfShown(id, &state)
    }

    private func room(_ id: String, _ action: RoomAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .refTapped(number):
            guard state.rooms[id: id]?.data?.lines.contains(where: { $0.number == number }) == true else { return .none }
            state.rooms[id: id]?.highlighted = [number]
            return .cancel(id: CancelID.roomHighlight(id))

        case let .transcript(action):
            return transcriptEdit(id, action, &state)

        case let .highlightExpired(lines):
            if state.rooms[id: id]?.highlighted == lines { state.rooms[id: id]?.highlighted = [] }
            return .none
        }
    }

    func openRoom(_ id: String, ref: ChatRef?, _ state: inout State) -> Effect<Action> {
        if !state.windowRequests.contains(id) { state.windowRequests.append(id) }
        if let room = state.rooms[id: id] {
            if let data = room.data {
                if let line = ref?.line(in: data.lines, basis: data.chatBasis) { state.rooms[id: id]?.highlighted = [line] }
            } else if let ref {
                state.rooms[id: id]?.pendingLine = ref
            }
            return .none
        }
        state.rooms.append(Room(id: id, pendingLine: ref))
        return loadRoom(id)
    }

    private func loadLiveRoom(_ state: State) -> Effect<Action> {
        guard let id = state.liveMeetingID, state.rooms[id: id] != nil else { return .none }
        return loadRoom(id)
    }

    func closeRoom(_ id: String, _ state: inout State) -> Effect<Action> {
        guard state.rooms.remove(id: id) != nil else { return .none }
        return .merge(.cancel(id: CancelID.room(id)), .cancel(id: CancelID.roomTranslation(id)), .cancel(id: CancelID.roomHighlight(id)))
    }

    func loadRoom(_ id: String) -> Effect<Action> {
        .run { [meeting] send in
            await send(.detailLoaded(await meeting.detail(id)))
        }
        .cancellable(id: CancelID.room(id), cancelInFlight: true)
    }

    func reload() -> Effect<Action> {
        .run { [meeting] send in
            await send(.meetingsLoaded(await meeting.meetings()))
        }
    }

    private func handle(_ event: MeetingEvent, _ state: inout State) -> Effect<Action> {
        switch event {
        case let .started(meta):
            state.phase = .recording(meta)
            state.liveMeetingID = meta.id
            if !state.windowRequests.contains(meta.id) { state.windowRequests.append(meta.id) }
            state.utterances = []
            state.partials = [:]
            state.levels = [:]
            state.levelTrail = LevelTrail()
            state.microphoneStatus = nil
            state.askContinue = nil
            state.remoteSilent = nil
            state.microphoneSilent = false
            state.lagging = 0
            if state.health != .good { state.health = .good }
            state.translation.lines = [:]
            state.liveChat = ChatPanel()
            state.liveChatMeetingID = nil
            state.liveHighlighted = []
            state.detection.beginRecording()
            return .merge(reload(), titleOnStart(meta, &state))
        case let .utterance(utterance):
            state.utterances.append(utterance)
            state.partials[utterance.channel] = nil
        case let .translation(line):
            state.translation.lines[line.id] = line.text
        case let .partial(channel, text):
            state.partials[channel] = text.isEmpty ? nil : text
        case let .level(track, dbfs):
            state.levels[track] = dbfs
            state.levelTrail.append(track, dbfs: dbfs)
            if track == .remote, dbfs >= AudioLevel.silenceThresholdDBFS { state.remoteSilent = nil }
        case let .microphone(status):
            state.microphoneStatus = status
        case .microphoneSilent:
            state.microphoneSilent = true
        case .microphoneResumed:
            state.microphoneSilent = false
            state.banner = .microphoneResumed
        case let .recognitionLagging(dropped):
            state.lagging = dropped
        case let .remoteSilent(cause):
            state.remoteSilent = cause
        case let .health(health):
            if state.health != health { state.health = health }
        case .askWithdrawn:
            if state.askContinue == .silence { state.askContinue = nil }
        case let .askContinue(reason):
            state.askContinue = reason
        case let .problem(problem):
            state.banner = MeetingMessages.problem(problem)
        case let .stopped(reason):
            state.phase = .idle
            state.askContinue = nil
            state.partials = [:]
            state.microphoneStatus = nil
            state.microphoneSilent = false
            if state.health != .good { state.health = .good }
            if let note = MeetingMessages.stopped(reason) { state.banner = note }
            return .merge(loadLiveRoom(state), endRecordingWatch(&state))
        }
        return .none
    }
}
