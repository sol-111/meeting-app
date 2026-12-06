import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct TranslationFeatureTests {
    let lines = LineNumbering.numbered([
        Utterance(id: UUID(0), speaker: .me, start: 1, end: 2, text: "Let's begin"),
        Utterance(id: UUID(1), speaker: SpeakerLabel(channel: .remote, number: 1), start: 5, end: 6, text: "Sure"),
    ])

    func data(translates: Bool, translations: [UUID: String] = [:]) -> MeetingDetailData {
        MeetingDetailData(meetingID: "a", lines: lines, naming: .final, language: .english, translates: translates, translations: translations)
    }

    @Test func 前の選択を引き継ぎ訳を出すなら言語のデータを確かめ選んだ内容で始める() async {
        let started = LockIsolated<[MeetingSetup]>([])
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translationReadiness = { language in language == .english ? .needsDownload : .installed }
            $0.meeting.start = { setup in
                started.withValue { $0.append(setup) }
                return AsyncStream { $0.finish() }
            }
            $0.meeting.meetings = { [] }
            $0.meeting.meetingApps = { AsyncStream { $0.finish() } }
        }
        await store.send(.preferencesLoaded(MeetingPreferences(language: .english, translate: true))) {
            $0.translation.language = .english
            $0.translation.enabled = true
        }
        await store.receive(\.translation.checked) { $0.translation.readiness = .needsDownload }
        await store.send(.translation(.languageChanged(.japanese))) {
            $0.translation.language = .japanese
            $0.translation.readiness = nil
        }
        await store.receive(\.translation.checked) { $0.translation.readiness = .installed }
        await store.send(.translation(.checked(.english, .unsupported)))
        await store.send(.translation(.toggled(false))) { $0.translation.enabled = false }
        await store.send(.translation(.languageChanged(.english))) {
            $0.translation.language = .english
            $0.translation.readiness = nil
        }
        await store.send(.startTapped) { $0.phase = .starting }
        await store.receive(\.streamEnded) { $0.phase = .idle }
        await store.receive(\.meetingsLoaded)
        #expect(started.value.map(\.language) == [.english])
        #expect(started.value.map(\.translate) == [false])
    }

    @Test func 録音中は言語と訳を出すを変えず届いた訳を行に付け次の録音で消す() async {
        let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, translate: true), startedAt: Date(timeIntervalSince1970: 0))
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.translation(.languageChanged(.english)))
        await store.send(.translation(.toggled(true)))
        await store.send(.event(.translation(TranslatedLine(id: UUID(3), text: "Hello")))) { $0.translation.lines = [UUID(3): "Hello"] }
        await store.send(.event(.problem(.translationFailed))) { $0.banner = .translationFailed }
        await store.send(.event(.started(meta))) {
            $0.liveMeetingID = meta.id
            $0.windowRequests = [meta.id]
            $0.translation.lines = [:]
        }
        await store.receive(\.meetingsLoaded)
    }

    @Test func 言語のデータを入れ終えたら確かめ直し入れられなければ知らせる() async {
        var state = MeetingFeature.State()
        state.translation.enabled = true
        state.translation.readiness = .needsDownload
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translationReadiness = { _ in .installed }
        }
        await store.send(.translation(.installTapped(.japanese, .list))) { $0.translation.installing = .init(language: .japanese, host: .list) }
        await store.send(.translation(.installFinished(.list, true))) { $0.translation.installing = nil }
        await store.receive(\.translation.checked) { $0.translation.readiness = .installed }
        await store.send(.translation(.installTapped(.japanese, .list))) { $0.translation.installing = .init(language: .japanese, host: .list) }
        await store.send(.translation(.installFinished(.list, false))) {
            $0.translation.installing = nil
            $0.banner = .translationInstallFailed
        }
        await store.receive(\.translation.checked)
    }

    @Test func 窓に戻ると録音の前の案内を確かめ直し入れている途中と訳を出さないときは確かめない() async {
        var state = MeetingFeature.State()
        state.translation.enabled = true
        state.translation.readiness = .needsDownload
        let readiness = LockIsolated(TranslationReadiness.needsDownload)
        let checks = LockIsolated(0)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translationReadiness = { _ in
                checks.withValue { $0 += 1 }
                return readiness.value
            }
        }
        await store.send(.translation(.windowActivated))
        await store.receive(\.translation.checked)
        readiness.setValue(.installed)
        await store.send(.translation(.windowActivated))
        await store.receive(\.translation.checked) { $0.translation.readiness = .installed }
        await store.send(.translation(.installTapped(.japanese, .list))) { $0.translation.installing = .init(language: .japanese, host: .list) }
        await store.send(.translation(.windowActivated))
        await store.send(.translation(.installFinished(.list, true))) { $0.translation.installing = nil }
        await store.receive(\.translation.checked)
        await store.send(.translation(.toggled(false))) { $0.translation.enabled = false }
        await store.send(.translation(.windowActivated))
        #expect(checks.value == 3)
    }

    @Test func 録音中に窓に戻っても録音の前の案内は確かめない() async {
        var state = MeetingFeature.State()
        state.phase = .recording(MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, translate: true), startedAt: Date(timeIntervalSince1970: 0)))
        state.translation.enabled = true
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translationReadiness = { _ in
                Issue.record("録音中は確かめない")
                return .installed
            }
        }
        await store.send(.translation(.windowActivated))
    }

    @Test func 窓に戻ると会議の画面で入っていなかった訳をやり直す() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data(translates: true))]
        state.rooms[id: "a"]?.translation.unavailable = .needsDownload
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translateDetail = { _ in [UUID(0): "始めましょう"] }
        }
        await store.send(.translation(.windowActivated)) {
            $0.rooms[id: "a"]?.translation = MeetingFeature.DetailTranslation(running: true)
        }
        await store.receive(\.translation.detailTranslated) {
            $0.rooms[id: "a"]?.data?.translations = [UUID(0): "始めましょう"]
            $0.rooms[id: "a"]?.translation.running = false
        }
        await store.send(.translation(.windowActivated))
    }

    @Test func 訳を出す会議を開くとまだ訳していない行を訳し隠せる() async {
        let opened = data(translates: true)
        let translated = [UUID(0): "始めましょう", UUID(1): "はい"]
        let calls = LockIsolated(0)
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { _ in opened }
            $0.meeting.translateDetail = { _ in
                calls.withValue { $0 += 1 }
                return translated
            }
        }
        await store.send(.openTapped("a")) {
            $0.rooms.append(MeetingFeature.Room(id: "a"))
            $0.windowRequests.append("a")
        }
        await store.receive(\.detailLoaded) {
            $0.rooms[id: "a"] = MeetingFeature.Room(data: opened)
            $0.rooms[id: "a"]?.translation.running = true
        }
        await store.receive(\.translation.detailTranslated) {
            $0.rooms[id: "a"]?.data?.translations = translated
            $0.rooms[id: "a"]?.translation.running = false
        }
        await store.send(.translation(.detailToggled("a", false))) { $0.rooms[id: "a"]?.showsTranslation = false }
        #expect(calls.value == 1)
        await store.send(.translation(.detailTranslated(id: "b", [:])))
        await store.send(.translation(.detailFailed(id: "b", .failed)))
    }

    @Test func 訳を出さない会議は開いても訳さず出すと訳し言語のデータが無ければ入れる案内を出す() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data(translates: false))]
        let installed = LockIsolated(false)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translateDetail = { _ in
                guard installed.value else { throw TranslationFailure.notInstalled }
                return [UUID(1): "はい"]
            }
        }
        #expect(store.state.rooms[id: "a"]?.showsTranslation == false)
        await store.send(.translation(.detailToggled("a", true))) {
            $0.rooms[id: "a"]?.showsTranslation = true
            $0.rooms[id: "a"]?.translation.running = true
        }
        await store.receive(\.translation.detailFailed) {
            $0.rooms[id: "a"]?.translation.running = false
            $0.rooms[id: "a"]?.translation.unavailable = .needsDownload
        }
        installed.setValue(true)
        await store.send(.translation(.installTapped(.english, .room("a")))) { $0.translation.installing = .init(language: .english, host: .room("a")) }
        await store.send(.translation(.installFinished(.room("a"), true))) {
            $0.translation.installing = nil
            $0.rooms[id: "a"]?.translation = MeetingFeature.DetailTranslation(running: true)
        }
        await store.receive(\.translation.detailTranslated) {
            $0.rooms[id: "a"]?.data?.translations = [UUID(1): "はい"]
            $0.rooms[id: "a"]?.translation.running = false
        }
    }

    @Test func 言語のデータは押した窓だけで入れ別の窓からは重ねず閉じたら確かめ直す() async {
        var state = MeetingFeature.State()
        state.translation.enabled = true
        state.translation.readiness = .needsDownload
        state.rooms = [MeetingFeature.Room(data: data(translates: true))]
        state.rooms[id: "a"]?.translation.unavailable = .needsDownload
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translationReadiness = { _ in .needsDownload }
            $0.meeting.translateDetail = { _ in throw TranslationFailure.notInstalled }
        }
        await store.send(.translation(.installTapped(.english, .room("a")))) { $0.translation.installing = .init(language: .english, host: .room("a")) }
        await store.send(.translation(.installTapped(.japanese, .list)))
        await store.send(.translation(.installFinished(.list, false)))
        await store.send(.translation(.installHostClosed(.list)))
        await store.send(.translation(.installHostClosed(.room("a")))) {
            $0.translation.installing = nil
            $0.rooms[id: "a"]?.translation = MeetingFeature.DetailTranslation(running: true)
        }
        await store.receive(\.translation.checked)
        await store.receive(\.translation.detailFailed) {
            $0.rooms[id: "a"]?.translation.running = false
            $0.rooms[id: "a"]?.translation.unavailable = .needsDownload
        }
        await store.send(.translation(.installFinished(.room("a"), false)))
        await store.send(.translation(.installTapped(.japanese, .list))) { $0.translation.installing = .init(language: .japanese, host: .list) }
    }

    @Test func 会議の画面で訳せなければ知らせ閉じたら訳すのを止める() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data(translates: false))]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translateDetail = { _ in throw TranslationFailure.failed }
        }
        await store.send(.translation(.detailToggled("a", true))) {
            $0.rooms[id: "a"]?.showsTranslation = true
            $0.rooms[id: "a"]?.translation.running = true
        }
        await store.receive(\.translation.detailFailed) {
            $0.rooms[id: "a"]?.translation.running = false
            $0.banner = .translationDetailFailed
        }
        await store.send(.roomClosed("a")) {
            $0.rooms = []
        }
        await store.send(.translation(.detailToggled("a", true)))
    }

    @Test func 会議の画面で対応しない言語は入れる案内を出さず取り消しは知らせない() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data(translates: true))]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        }
        await store.send(.translation(.detailFailed(id: "a", .unsupported))) {
            $0.rooms[id: "a"]?.translation.unavailable = .unsupported
        }
        await store.send(.translation(.installFinished(.list, true)))
        await store.send(.translation(.detailFailed(id: "a", .cancelled)))
    }

    @Test func 会議を消すときは開いていたその会議の訳を止める() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data(translates: true))]
        let deleted = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.translateDetail = { _ in
                try await Task.never()
                return [:]
            }
            $0.meeting.delete = { id in deleted.withValue { $0.append(id) } }
            $0.meeting.meetings = { [] }
        }
        await store.send(.translation(.detailToggled("a", true))) { $0.rooms[id: "a"]?.translation.running = true }
        await store.send(.deleteTapped("a")) { $0.deleteCandidate = "a" }
        await store.send(.deleteConfirmed) {
            $0.deleteCandidate = nil
            $0.rooms = []
        }
        await store.receive(\.deleted) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .trashed(""), place: .list)
        }
        await store.receive(\.meetingsLoaded)
        #expect(deleted.value == ["a"])
    }

    @Test func 言語と訳の案内の文言() {
        #expect(MeetingMessages.language(.japanese) == .languageJapanese)
        #expect(MeetingMessages.language(.english) == .languageEnglish)
        #expect(MeetingMessages.translationReadiness(.installed) == nil)
        #expect(MeetingMessages.translationReadiness(.needsDownload) == .translationNeedsDownload)
        #expect(MeetingMessages.translationReadiness(.unsupported) == .translationUnsupported)
        #expect(MeetingMessages.problem(.translationFailed) == .translationFailed)
    }
}
