import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private struct Broken: Error {}

@MainActor
@Suite struct ProfileFeatureTests {
    nonisolated static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])

    @Test func 開くと名前とアイコンを読み2度目は読まない() async {
        let store = TestStore(initialState: ProfileFeature.State()) {
            ProfileFeature()
        } withDependencies: {
            $0.meeting.preferences = { MeetingPreferences(selfName: "清野") }
            $0.meeting.avatar = { Self.jpeg }
        }
        await store.send(.task) { $0.loaded = true }
        await store.receive(\.loaded) {
            $0.savedName = "清野"
            $0.name = "清野"
            $0.avatar = Self.jpeg
            $0.revision = 1
        }
        #expect(store.state.displayName == "清野")
        await store.send(.task)
    }

    @Test func 名前を決めると保存しtxtを書き直して会議を読み直させる() async {
        let clock = TestClock()
        let saved = LockIsolated<[String?]>([])
        let store = TestStore(initialState: ProfileFeature.State(loaded: true)) {
            ProfileFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.meeting.saveSelfName = { name in
                saved.withValue { $0.append(name) }
                return 3
            }
        }
        await store.send(.nameEdited("  清野 ")) { $0.name = "  清野 " }
        await store.send(.nameCommitted) { $0.saving = true }
        await store.receive(\.nameSaved) {
            $0.saving = false
            $0.savedName = "清野"
            $0.name = "清野"
            $0.notice = .nameSaved(rewritten: 3)
        }
        await store.receive(.delegate(.nameChanged))
        await clock.advance(by: ProfileFeature.noticeDuration)
        await store.receive(\.noticeDismissed) { $0.notice = nil }
        #expect(saved.value == ["清野"])
        // 変わっていなければ保存しない
        await store.send(.nameCommitted)
    }

    @Test func 長すぎる名前は保存せず前の名前に戻す() async {
        let store = TestStore(initialState: ProfileFeature.State(name: "清野", savedName: "清野", loaded: true)) { ProfileFeature() }
        let long = String(repeating: "あ", count: SpeakerNames.maxLength + 1)
        await store.send(.nameEdited(long)) { $0.name = long }
        await store.send(.nameCommitted) { $0.name = "清野" }
    }

    @Test func 空にすると自分に戻し書けなければ知らせる() async {
        let store = TestStore(initialState: ProfileFeature.State(name: "清野", savedName: "清野", loaded: true)) {
            ProfileFeature()
        } withDependencies: {
            $0.meeting.saveSelfName = { _ in throw Broken() }
        }
        await store.send(.nameEdited("")) { $0.name = "" }
        await store.send(.nameCommitted) { $0.saving = true }
        await store.receive(\.writeFailed) {
            $0.saving = false
            $0.name = "清野"
            $0.notice = .writeFailed
        }
    }

    @Test func アイコンを替えると保存し外すと初めのアイコンに戻す() async {
        let clock = TestClock()
        let written = LockIsolated<[Data]>([])
        let removed = LockIsolated(0)
        let store = TestStore(initialState: ProfileFeature.State(loaded: true)) {
            ProfileFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.meeting.saveAvatar = { data in written.withValue { $0.append(data) } }
            $0.meeting.removeAvatar = { removed.withValue { $0 += 1 } }
        }
        await store.send(.avatarRemoveTapped)
        await store.send(.avatarRendered(Self.jpeg))
        await store.receive(\.avatarSaved) {
            $0.avatar = Self.jpeg
            $0.revision = 1
            $0.notice = .avatarSaved
        }
        await store.send(.avatarRemoveTapped)
        await store.receive(\.avatarSaved) {
            $0.avatar = nil
            $0.revision = 2
            $0.notice = .avatarRemoved
        }
        await store.send(.avatarFailed(.tooLarge)) { $0.notice = .avatarFailed(.tooLarge) }
        await clock.advance(by: ProfileFeature.noticeDuration)
        await store.send(.noticeDismissed) { $0.notice = nil }
        #expect(written.value == [Self.jpeg])
        #expect(removed.value == 1)
    }

    @Test func 名前が変わると一覧と開いている会議の窓を読み直す() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(id: "2026-12-07_100000")]
        let details = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
            $0.meeting.detail = { id in
                details.withValue { $0.append(id) }
                return MeetingDetailData(meetingID: id, lines: [], naming: .final)
            }
        }
        store.exhaustivity = .off
        await store.send(.profile(.delegate(.nameChanged)))
        await store.receive(\.meetingsLoaded)
        await store.receive(\.detailLoaded)
        #expect(details.value == ["2026-12-07_100000"])
    }
}

/// 話者に名前の欄（自分の欄は出さず、対面の話者に「これは自分」）
@Suite struct NamingSelfTests {
    let speaker1 = SpeakerLabel(channel: .inPerson, number: 1)
    let speaker2 = SpeakerLabel(channel: .inPerson, number: 2)
    let remote1 = SpeakerLabel(channel: .remote, number: 1)

    func samples(_ labels: [SpeakerLabel]) -> [SpeakerSample] { labels.map { SpeakerSample(label: $0, texts: ["…"]) } }

    @Test func 自分の欄は出さず前に付けた自分の名前は消さない() {
        let naming = MeetingFeature.Naming(
            meetingID: "a", samples: samples([.me, remote1]), drafts: [.me: "前の名前", remote1: "佐藤"],
            base: SpeakerNames([.me: "前の名前"])
        )
        #expect(naming.samples.map(\.label) == [remote1])
        #expect(naming.names.names[.me] == "前の名前")
        #expect(naming.names.names[remote1] == "佐藤")
    }

    @Test func これは自分は1人だけでもう一度押すと外す() {
        var naming = MeetingFeature.Naming(meetingID: "a", samples: samples([speaker1, speaker2, remote1]), drafts: [speaker1: "自分"])
        #expect(naming.selfLabel == speaker1)
        naming.toggleSelf(speaker2)
        #expect(naming.selfLabel == speaker2)
        #expect(naming.names.isSelf(speaker1) == false)
        #expect(naming.names.isSelf(speaker2))
        naming.toggleSelf(speaker2)
        #expect(naming.selfLabel == nil)
        naming.toggleSelf(remote1)
        #expect(naming.selfLabel == nil)
    }

    @Test func 設定の名前を対面の話者に打っても自分の印にする() {
        let naming = MeetingFeature.Naming(
            meetingID: "a", samples: samples([speaker1, speaker2]), drafts: [speaker2: "清野"],
            base: SpeakerNames(selfName: "清野")
        )
        let names = naming.names
        #expect(names.isSelf(speaker2))
        #expect(names.names[speaker2] == VoiceSelfNaming.name)
        #expect(names.name(for: speaker2, .final) == "清野")
    }

    @Test func これは自分を押すと保存する名前は自分の印で声を覚える側に回る() {
        var naming = MeetingFeature.Naming(meetingID: "a", samples: samples([speaker1, speaker2]), drafts: [:])
        naming.toggleSelf(speaker1)
        let outcome = VoiceSelfNaming.apply(old: SpeakerNames(), new: naming.names, automatic: nil)
        #expect(outcome.learn == [speaker1])
    }
}
