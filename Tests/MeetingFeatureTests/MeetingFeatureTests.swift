import ComposableArchitecture
import DesignSystem
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@Suite struct MeetingTextTests {
    @Test func 全ケースがカタログに日本語の値を持つ() {
        for key in MeetingText.allCases {
            #expect(key.text != key.rawValue, "\(key.rawValue) の値がカタログに無い")
            #expect(key.text.isEmpty == false)
        }
    }

    @Test func キーは重ならない() {
        #expect(Set(MeetingText.allCases.map(\.rawValue)).count == MeetingText.allCases.count)
    }

    @Test func カタログのキーはすべてenumにある() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MeetingFeature/Resources/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog))
        let strings = try #require((json as? [String: Any])?["strings"] as? [String: Any])
        let known = Set(MeetingText.allCases.map(\.rawValue))
        #expect(Set(strings.keys).subtracting(known).sorted() == [])
    }
}

@Suite struct MeetingMessagesTests {
    @Test func 対応表() {
        #expect(MeetingMessages.start(.diskSpace(1)) == .failDiskSpace)
        #expect(MeetingMessages.problem(.diskSpaceLow(.low)) == .diskSpaceLow)
        #expect(MeetingMessages.problem(.diskSpaceLow(.critical)) == .diskSpaceCritical)
        #expect(MeetingMessages.start(nil) == .failUnknown)
        #expect(MeetingMessages.start(.microphoneBluetoothOnly) == .failMicrophoneBluetoothOnly)
        #expect(MeetingMessages.microphone(.builtIn) == .microphoneBuiltIn)
        #expect(MeetingMessages.transport(.bluetoothLE) == .transportBluetoothLE)
        let status = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)
        #expect(MeetingMessages.microphoneLine(status) == "自分の声: MacBook Pro のマイク（内蔵）")
        #expect(MeetingMessages.stopped(.user) == nil)
        #expect(MeetingMessages.stopped(.appQuit) == nil)
        #expect(MeetingMessages.stopped(.sleep) == .stoppedSleep)
        #expect(MeetingMessages.step(.waiting) == nil)
        #expect(MeetingMessages.step(.transcribing) == .stepTranscribing)
        #expect(MeetingMessages.ask(.longRecording) == .askContinueLong)
        #expect(MeetingMessages.finalize(.failed(.write)) == .finalizeFailed)
        #expect(MeetingMessages.finalizeFailure(.modelsMissing) == .failureModelsMissing)
        #expect(MeetingMessages.problem(.remoteUnavailable) == .remoteUnavailable)
        #expect(MeetingMessages.scene(.roomToWeb) == .sceneRoomToWeb)
        #expect(MeetingMessages.level(.remote) == .levelRemote)
        #expect(MeetingMessages.remoteSilent(.permission) == .remoteSilent)
        #expect(MeetingMessages.remoteSilent(.deviceChanged) == .remoteSilentDeviceChanged)
        #expect(MeetingMessages.problem(.remoteLost) == .remoteLost)
        #expect(MeetingMessages.finalizeFailure(.audioMissing) == .failureAudioMissing)
    }
}

@MainActor
@Suite struct MeetingFeatureTests {
    let meta = MeetingMeta(id: "2026-11-12_130506", setup: MeetingSetup(scene: .web, tags: ["acme"]), startedAt: Date(timeIntervalSince1970: 0))
    var summary: MeetingSummary { MeetingSummary(meta: meta, hasAudio: true) }
    let mine = Utterance(id: UUID(0), speaker: .me, start: 0, end: 1, text: "はい")

    @Test func 開くとタグと会議と確定が済んでいない会議を読み込む() async {
        let summary = self.summary
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.customTags = { ["定例"] }
            $0.meeting.meetings = { [summary] }
            $0.meeting.unfinished = { [summary] }
            $0.meeting.finalizeUpdates = { AsyncStream { $0.finish() } }
            $0.meeting.audioRetention = { AudioRetentionReport(expiring: [summary.id: Date(timeIntervalSince1970: 86_400)]) }
            $0.meeting.modelsReady = { false }
            $0.meeting.preferences = { MeetingPreferences(microphone: .builtIn) }
            $0.meeting.meetingApps = { AsyncStream { $0.finish() } }
        }
        await store.send(.task) { $0.hasLoaded = true }
        await store.receive(\.meetingsLoaded) { $0.meetings = [self.summary] }
        await store.receive(\.tagsLoaded) {
            $0.customTags = ["定例"]
        }
        await store.receive(\.preferencesLoaded) {
            $0.microphone = .builtIn
        }
        await store.receive(\.retentionApplied) { $0.audioExpiring = [self.summary.id: Date(timeIntervalSince1970: 86_400)] }
        await store.receive(\.unfinishedLoaded) { $0.unfinished = [self.summary] }
        await store.receive(\.meetingsLoaded)
        await store.receive(\.modelsChecked) { $0.modelsReady = false }
        await store.send(.task)
    }

    @Test func 起動の点検で音声の無い待ちの会議が失敗に直ると一覧を読み直す() async {
        let waiting = MeetingSummary(meta: meta, hasAudio: false)
        var failedMeta = meta
        failedMeta.finalize = .failed(.audioMissing)
        let failed = MeetingSummary(meta: failedMeta, hasAudio: false)
        let checked = LockIsolated(false)
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.customTags = { [] }
            $0.meeting.preferences = { MeetingPreferences() }
            $0.meeting.audioRetention = { AudioRetentionReport() }
            $0.meeting.meetings = { checked.value ? [failed] : [waiting] }
            $0.meeting.unfinished = {
                checked.setValue(true)
                return []
            }
            $0.meeting.finalizeUpdates = { AsyncStream { $0.finish() } }
            $0.meeting.modelsReady = { true }
            $0.meeting.meetingApps = { AsyncStream { $0.finish() } }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.meetingsLoaded) { $0.meetings = [waiting] }
        await store.receive(\.unfinishedLoaded)
        await store.receive(\.meetingsLoaded) { $0.meetings = [failed] }
        #expect(store.state.meetings[0].meta.finalize == .failed(.audioMissing))
        await store.skipReceivedActions()
    }

    @Test func 選んだ内容で録音を始め発言を出し止める() async {
        let (events, continuation) = AsyncStream.makeStream(of: MeetingEvent.self)
        let started = LockIsolated<MeetingSetup?>(nil)
        let stopped = LockIsolated(false)
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { setup in
                started.setValue(setup)
                return events
            }
            $0.meeting.stop = {
                stopped.setValue(true)
                continuation.yield(.stopped(.user))
                continuation.finish()
            }
            $0.meeting.meetings = { [] }
            $0.meeting.meetingApps = { AsyncStream { $0.finish() } }
        }
        await store.send(.sceneChanged(.roomToWeb)) { $0.scene = .roomToWeb }
        await store.send(.tagsLoaded(custom: ["定例", "acme"])) {
            $0.customTags = ["定例", "acme"]
        }
        await store.send(.tagToggled("定例")) { $0.tags = ["定例"] }
        await store.send(.tagToggled("acme")) { $0.tags = ["定例", "acme"] }
        await store.send(.microphoneChanged(.systemDefault)) { $0.microphone = .systemDefault }
        await store.send(.startTapped) { $0.phase = .starting }

        continuation.yield(.started(meta))

        await store.receive(\.event) {

            $0.phase = .recording(self.meta)

            $0.liveMeetingID = self.meta.id

            $0.windowRequests = [self.meta.id]

        }
        await store.receive(\.meetingsLoaded)
        #expect(started.value == MeetingSetup(scene: .roomToWeb, tags: ["定例", "acme"], microphone: .systemDefault))
        await store.send(.sceneChanged(.web))
        await store.send(.microphoneChanged(.builtIn))
        await store.send(.preferencesLoaded(MeetingPreferences(microphone: .builtIn)))
        await store.send(.tagToggled("acme"))

        continuation.yield(.partial(.me, "は"))
        await store.receive(\.event) { $0.partials = [.me: "は"] }
        continuation.yield(.utterance(mine))
        await store.receive(\.event) {
            $0.utterances = [self.mine]
            $0.partials = [:]
        }
        continuation.yield(.level(.remote, -20))
        await store.receive(\.event) {
            $0.levels = [.remote: -20]
            $0.levelTrail.append(.remote, dbfs: -20)
        }
        let status = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: true)
        continuation.yield(.microphone(status))
        await store.receive(\.event) { $0.microphoneStatus = status }
        continuation.yield(.recognitionLagging(dropped: 3))
        await store.receive(\.event) { $0.lagging = 3 }
        continuation.yield(.remoteSilent(.deviceChanged))
        await store.receive(\.event) { $0.remoteSilent = .deviceChanged }
        continuation.yield(.level(.remote, -30))
        await store.receive(\.event) {
            $0.levels = [.remote: -30]
            $0.levelTrail.append(.remote, dbfs: -30)
            $0.remoteSilent = nil
        }
        continuation.yield(.problem(.inputRebuilt))
        await store.receive(\.event) { $0.banner = .inputRebuilt }
        await store.send(.bannerDismissed) { $0.banner = nil }

        await store.send(.stopTapped) { $0.phase = .stopping }
        await store.receive(\.event) {
            $0.phase = .idle
            $0.microphoneStatus = nil
        }
        await store.receive(\.streamEnded)
        await store.receive(\.meetingsLoaded)
        #expect(stopped.value)
    }

    @Test func 始められなければ理由を出して待機に戻る() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { _ in throw StartFailure.diskSpace(1_000) }
        }
        await store.send(.startTapped) { $0.phase = .starting }
        await store.receive(\.startFailed) {
            $0.phase = .idle
            $0.banner = .failDiskSpace
        }
    }

    @Test func 想定外の失敗も待機に戻る() async {
        struct Other: Error {}
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { _ in throw Other() }
        }
        await store.send(.startTapped) { $0.phase = .starting }
        await store.receive(\.startFailed) {
            $0.phase = .idle
            $0.banner = .failUnknown
        }
    }

    func recordingState() -> MeetingFeature.State {
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        return state
    }

    @Test func 続けるか尋ねられ続けると答える() async {
        let continued = LockIsolated(false)
        let store = TestStore(initialState: recordingState()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.continueRecording = { continued.setValue(true) }
        }
        await store.send(.event(.askContinue(.silence))) { $0.askContinue = .silence }
        await store.send(.continueTapped) { $0.askContinue = nil }
        #expect(continued.value)
    }

    @Test func 声が戻って無音の確認が取り下げられたら消す() async {
        let store = TestStore(initialState: recordingState()) { MeetingFeature() }
        await store.send(.event(.askContinue(.silence))) { $0.askContinue = .silence }
        await store.send(.event(.askWithdrawn)) { $0.askContinue = nil }
        await store.send(.event(.askContinue(.longRecording))) { $0.askContinue = .longRecording }
        await store.send(.event(.askWithdrawn))
    }

    @Test func 自分の声が録れていなければ機器の名前で出し戻ったら消して知らせる() async {
        let builtIn = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)
        let store = TestStore(initialState: recordingState()) { MeetingFeature() }
        await store.send(.event(.microphone(builtIn))) { $0.microphoneStatus = builtIn }
        await store.send(.event(.microphoneSilent)) { $0.microphoneSilent = true }
        #expect(MeetingMessages.microphoneSilent(builtIn).contains("MacBook Pro のマイク"))
        await store.send(.event(.microphoneResumed)) {
            $0.microphoneSilent = false
            $0.banner = .microphoneResumed
        }
        await store.send(.event(.microphoneSilent)) { $0.microphoneSilent = true }
        await store.send(.event(.stopped(.user))) {
            $0.phase = .idle
            $0.microphoneStatus = nil
            $0.microphoneSilent = false
        }
        #expect(MeetingMessages.microphoneSilent(nil) == MeetingText.microphoneSilent.text)
    }

    @Test func 答えが無く止まったら理由を出す() async {
        let store = TestStore(initialState: recordingState()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.event(.askContinue(.longRecording))) { $0.askContinue = .longRecording }
        await store.send(.event(.stopped(.noAnswer))) {
            $0.phase = .idle
            $0.askContinue = nil
            $0.banner = .stoppedNoAnswer
        }
    }

    @Test func 会議を確かめてから消す() async {
        let deleted = LockIsolated<String?>(nil)
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: meta, hasAudio: false)]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.delete = { id in deleted.setValue(id) }
            $0.meeting.meetings = { [] }
        }
        await store.send(.deleteTapped(meta.id)) { $0.deleteCandidate = self.meta.id }
        await store.send(.deleteCancelled) { $0.deleteCandidate = nil }
        #expect(deleted.value == nil)
        await store.send(.deleteTapped(meta.id)) { $0.deleteCandidate = self.meta.id }
        await store.send(.deleteConfirmed) { $0.deleteCandidate = nil }
        // ゴミ箱に移したことを、会議名と戻し方を添えて知らせる
        await store.receive(\.deleted) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .trashed(MeetingSummary(meta: self.meta, hasAudio: false).displayTitle()), place: .list)
        }
        await store.receive(\.meetingsLoaded) { $0.meetings = [] }
        #expect(deleted.value == meta.id)
    }

    @Test func 消せなければ理由を出す() async {
        struct Failed: Error {}
        var state = MeetingFeature.State()
        state.deleteCandidate = meta.id
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.delete = { _ in throw Failed() }
        }
        await store.send(.deleteConfirmed) { $0.deleteCandidate = nil }
        await store.receive(\.deleteFailed) { $0.banner = .deleteFailed }
    }

    @Test func 二の進み具合と済んだら一覧を読み直す() async {
        var state = MeetingFeature.State()
        state.unfinished = [summary]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        let running = FinalizeProgress(meetingID: meta.id, step: .transcribing, fraction: 0.5, state: .running)
        await store.send(.finalizeUpdated(running)) { $0.finalize = [self.meta.id: running] }
        let done = FinalizeProgress(meetingID: meta.id, step: .writing, fraction: 1, state: .done)
        await store.send(.finalizeUpdated(done)) {
            $0.finalize = [self.meta.id: done]
            $0.unfinished = []
        }
        await store.receive(\.meetingsLoaded)
    }

    @Test func 確定をやり直すか確かめてから音声を消す() async {
        var state = MeetingFeature.State()
        state.unfinished = [summary, MeetingSummary(meta: MeetingMeta(id: "b", setup: MeetingSetup(scene: .web), startedAt: .distantPast), hasAudio: true)]
        let calls = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.refinalize = { id in calls.withValue { $0.append("re:" + id) } }
            $0.meeting.discardAudio = { id in calls.withValue { $0.append("rm:" + id) } }
            $0.meeting.meetings = { [] }
        }
        await store.send(.refinalizeTapped(meta.id)) { $0.unfinished.removeFirst() }
        await store.send(.discardAudioTapped("b")) { $0.discardAudioCandidate = "b" }
        await store.send(.discardAudioCancelled) { $0.discardAudioCandidate = nil }
        #expect(calls.value == ["re:" + meta.id])
        await store.send(.discardAudioConfirmed)
        await store.send(.discardAudioTapped("b")) { $0.discardAudioCandidate = "b" }
        await store.send(.discardAudioConfirmed) {
            $0.discardAudioCandidate = nil
            $0.unfinished = []
        }
        await store.receive(\.meetingsLoaded)
        #expect(calls.value == ["re:" + meta.id, "rm:b"])
    }

    @Test func 期限を過ぎた音声を消したら知らせて一覧を読み直す() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.retentionApplied(AudioRetentionReport(deleted: ["a"]))) { $0.banner = .audioExpired }
        await store.receive(\.meetingsLoaded)
    }

    @Test func モデルを置き進み具合を出し済めば案内を消す() async {
        var state = MeetingFeature.State()
        state.modelsReady = false
        let progress = ModelInstallProgress.downloading(model: 1, models: 2, done: 3, total: 4)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.installModels = {
                AsyncStream { c in
                    c.yield(progress)
                    c.yield(.finished)
                    c.finish()
                }
            }
        }
        await store.send(.installModelsTapped) { $0.modelInstall = .downloading(model: 1, models: 1, done: 0, total: 0) }
        await store.receive(\.modelInstallUpdated) { $0.modelInstall = progress }
        await store.receive(\.modelInstallUpdated) {
            $0.modelInstall = nil
            $0.modelsReady = true
        }
    }

    @Test func 置いている途中は押しても始め直さない() async {
        var state = MeetingFeature.State()
        state.modelInstall = .downloading(model: 1, models: 2, done: 0, total: 1)
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.installModelsTapped)
    }

    @Test func モデルを置けなければ理由を出す() async {
        var state = MeetingFeature.State()
        state.modelsReady = false
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.installModels = { AsyncStream { $0.yield(.failed(.network)); $0.finish() } }
        }
        await store.send(.installModelsTapped) { $0.modelInstall = .downloading(model: 1, models: 1, done: 0, total: 0) }
        await store.receive(\.modelInstallUpdated) {
            $0.modelInstall = nil
            $0.banner = .modelsFailedNetwork
        }
        #expect(store.state.modelsReady == false)
    }

    @Test func 一覧から確定をやり直す() async {
        var state = MeetingFeature.State()
        state.audioExpiring = [meta.id: Date()]
        let calls = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.refinalize = { id in calls.withValue { $0.append(id) } }
        }
        await store.send(.refinalizeTapped(meta.id)) { $0.audioExpiring = [:] }
        #expect(calls.value == [meta.id])
    }

    @Test func 音声を消せなければ専用の理由を出す() async {
        struct Busy: Error {}
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.discardAudio = { _ in throw Busy() }
            $0.meeting.meetings = { [] }
        }
        await store.send(.discardAudioTapped("a")) { $0.discardAudioCandidate = "a" }
        await store.send(.discardAudioConfirmed) { $0.discardAudioCandidate = nil }
        await store.receive(\.discardAudioFailed) { $0.banner = .discardAudioFailed }
        await store.receive(\.meetingsLoaded)
    }

    @Test func 消えたタグは外す() async {
        var state = MeetingFeature.State()
        state.tags = ["gone", "acme", "定例", "古いタグ"]
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.tagsLoaded(custom: ["定例", "acme"])) {
            $0.customTags = ["定例", "acme"]
            $0.tags = ["acme", "定例"]
        }
    }

    @Test func 新しいタグを作って付ける() async {
        let added = LockIsolated<[String]>([])
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.addTag = { name in
                added.withValue { $0.append(name) }
                return ["定例", "acme", name]
            }
        }
        await store.send(.tagsLoaded(custom: ["定例", "acme"])) {
            $0.customTags = ["定例", "acme"]
        }
        await store.send(.newTagChanged("  ")) { $0.newTagText = "  " }
        await store.send(.newTagSubmitted)
        await store.send(.newTagChanged(" 採用 ")) { $0.newTagText = " 採用 " }
        await store.send(.newTagSubmitted)
        await store.receive(\.tagAdded) {
            $0.customTags = ["定例", "acme", "採用"]
            $0.newTagText = ""
            $0.tags = ["採用"]
        }
        #expect(added.value == ["採用"])
        await store.send(.newTagChanged("acme")) { $0.newTagText = "acme" }
        await store.send(.newTagSubmitted) {
            $0.newTagText = ""
            $0.tags = ["採用", "acme"]
        }
        #expect(added.value == ["採用"])
    }

    @Test func 候補から選ぶと付けて入力を空にする() async {
        var state = MeetingFeature.State()
        state.customTags = ["acme", "定例", "社内定例"]
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.newTagChanged("定")) { $0.newTagText = "定" }
        #expect(store.state.tagSuggestions == ["定例", "社内定例"])
        #expect(store.state.creatableTag == "定")
        await store.send(.tagPicked("社内定例")) {
            $0.tags = ["社内定例"]
            $0.newTagText = ""
        }
        await store.send(.tagPicked("無い"))
    }

    @Test func タグを作れなければ知らせる() async {
        struct Broken: Error {}
        var state = MeetingFeature.State()
        state.newTagText = "採用"
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.addTag = { _ in throw Broken() }
        }
        await store.send(.newTagSubmitted)
        await store.receive(\.tagAddFailed) { $0.banner = .tagAddFailed }
    }

    @Test func 話者に名前を付けて保存する() async {
        let remote1 = SpeakerLabel(channel: .remote, number: 1)
        var meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0), finalize: .done)
        meta.speakerNames = SpeakerNames([.me: "村本"])
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: meta, hasAudio: false)]
        let utterances = [
            Utterance(id: UUID(0), speaker: .me, start: 0, end: 1, text: "はい"),
            Utterance(id: UUID(1), speaker: remote1, start: 1, end: 2, text: "どうも"),
        ]
        let saved = LockIsolated<SpeakerNames?>(nil)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.transcript = { _ in utterances }
            $0.meeting.setSpeakerNames = { _, names in saved.setValue(names) }
            $0.meeting.meetings = { [] }
        }
        await store.send(.namingTapped("a"))
        await store.receive(\.namingLoaded) {
            $0.naming = MeetingFeature.Naming(
                meetingID: "a",
                samples: [SpeakerSample(label: .me, texts: ["はい"]), SpeakerSample(label: remote1, texts: ["どうも"])],
                drafts: [.me: "村本"]
            )
        }
        await store.send(.nameEdited(remote1, " 山田 ")) { $0.naming?.drafts[remote1] = " 山田 " }
        await store.send(.nameEdited(.me, "")) { $0.naming?.drafts[.me] = "" }
        await store.send(.namingSaveTapped)
        await store.receive(\.namingSaved) { $0.naming = nil }
        await store.receive(\.meetingsLoaded) { $0.meetings = [] }
        #expect(saved.value == SpeakerNames([remote1: "山田"]))
    }

    @Test func 名前を保存できなければ知らせ録音中の会議は開かない() async {
        struct Busy: Error {}
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        state.naming = MeetingFeature.Naming(meetingID: "x", samples: [], drafts: [:])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.setSpeakerNames = { _, _ in throw Busy() }
        }
        await store.send(.namingTapped(meta.id))
        await store.send(.namingSaveTapped)
        await store.receive(\.namingFailed) {
            $0.naming = nil
            $0.banner = .namingFailed
        }
    }

    @Test func 選べないタグは付けない() async {
        let store = TestStore(initialState: MeetingFeature.State()) { MeetingFeature() }
        await store.send(.tagToggled("無い"))
    }
}

@Suite struct MeetingDisplayTests {
    @Test func 話者に名前を付けられるのは録音中でなく二が走っていない会議() {
        let summary = MeetingSummary(meta: MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: .distantPast, finalize: .done), hasAudio: false)
        #expect(MeetingDisplay.canName(summary, progress: nil, recordingID: nil))
        #expect(MeetingDisplay.canName(summary, progress: nil, recordingID: "a") == false)
        #expect(MeetingDisplay.canName(summary, progress: FinalizeProgress(meetingID: "a", step: .transcribing, fraction: 0.5, state: .running), recordingID: nil) == false)
    }

    let meta = MeetingMeta(id: "2026-11-12_130506", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 60), finalize: .failed(.transcription))

    @Test func 音の大きさを目盛りにする() {
        #expect(MeetingDisplay.levelFraction(-60) == 0)
        #expect(MeetingDisplay.levelFraction(-90) == 0)
        #expect(MeetingDisplay.levelFraction(-30) == 0.5)
        #expect(MeetingDisplay.levelFraction(0) == 1)
        #expect(MeetingDisplay.levelFraction(6) == 1)
        #expect(MeetingDisplay.levelFraction(.nan) == 0)
        #expect(MeetingDisplay.levelFraction(-.infinity) == 0)
    }

    @Test func 二の状態の1行() {
        let failed = MeetingDisplay.finalizeLine(state: .failed(.transcription), progress: nil, hasAudio: true)
        #expect(failed == .init(status: .finalizeFailed, failure: .failureTranscription, step: nil, fraction: nil, audioRetained: true))
        let running = FinalizeProgress(meetingID: meta.id, step: .transcribing, fraction: 1.5, state: .running)
        let line = MeetingDisplay.finalizeLine(state: .pending, progress: running, hasAudio: false)
        #expect(line == .init(status: .finalizeRunning, failure: nil, step: .stepTranscribing, fraction: 1, audioRetained: false))
        let waiting = FinalizeProgress(meetingID: meta.id, step: .waiting, state: .running)
        #expect(MeetingDisplay.finalizeLine(state: .pending, progress: waiting, hasAudio: true).step == nil)
        #expect(MeetingDisplay.finalizeLine(state: .done, progress: nil, hasAudio: false).status == .finalizeDone)
    }

    @Test func 一覧から確定をやり直せるか() {
        let failed = MeetingSummary(meta: meta, hasAudio: true)
        #expect(MeetingDisplay.canRefinalize(failed, progress: nil, recordingID: nil))
        #expect(MeetingDisplay.canRefinalize(failed, progress: nil, recordingID: meta.id) == false)
        #expect(MeetingDisplay.canRefinalize(MeetingSummary(meta: meta, hasAudio: false), progress: nil, recordingID: nil) == false)
        var pending = meta
        pending.finalize = .pending
        #expect(MeetingDisplay.canRefinalize(MeetingSummary(meta: pending, hasAudio: true), progress: nil, recordingID: nil))
        let queued = FinalizeProgress(meetingID: meta.id, step: .waiting, state: .pending)
        #expect(MeetingDisplay.canRefinalize(MeetingSummary(meta: pending, hasAudio: true), progress: queued, recordingID: nil) == false)
        let running = FinalizeProgress(meetingID: meta.id, step: .transcribing, state: .running)
        #expect(MeetingDisplay.canRefinalize(failed, progress: running, recordingID: nil) == false)
        var done = meta
        done.finalize = .done
        #expect(MeetingDisplay.canRefinalize(MeetingSummary(meta: done, hasAudio: true), progress: nil, recordingID: nil) == false)
    }

    @Test func モデルを置けなかった理由の文言() {
        for failure in ModelInstallFailure.allCases {
            #expect(MeetingMessages.modelInstallFailure(failure).text.isEmpty == false)
        }
        #expect(MeetingMessages.modelInstallFailure(.hashMismatch) == .modelsFailedHash)
    }
}

@Suite struct MeetingGuideTests {
    @Test func 会議の本文は会議の項目を順に持つ() {
        let doc = GuideDocument.meeting
        #expect(doc.sections.map(\.id) == GuideTopic.meetingTopics.map(\.rawValue))
        for section in doc.sections {
            #expect(section.blocks.isEmpty == false, "\(section.id)")
        }
    }
}
