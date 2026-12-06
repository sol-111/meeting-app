import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct GlossaryCandidatesFeatureTests {
    nonisolated static let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, tags: ["acme"]), startedAt: Date(timeIntervalSince1970: 0), finalize: .done)
    nonisolated static let found = GlossaryCandidateSet(createdAt: Date(timeIntervalSince1970: 10), items: [
        GlossaryCandidate(wrong: "クロードコード", correct: "Claude Code", lines: [3, 7], context: "クロードコードを入れました"),
        GlossaryCandidate(wrong: "ソランサス", correct: "Solanthus", lines: [5], context: "ソランサスの件"),
    ], costUSD: 0.02)

    static func state() -> MeetingFeature.State {
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: meta, hasAudio: false)]
        return state
    }

    @Test func 押すと探し_直して選び_取り込むと辞書と画面を当て直す() async {
        let imported = LockIsolated<(String, [GlossaryPick], GlossaryScope)?>(nil)
        let glossary = Glossary(tags: ["acme": [GlossaryEntry(term: "Claude Code", variants: ["クロードコード"])]])
        let detail = MeetingDetailData(meetingID: "a", lines: [], naming: .final)
        let store = TestStore(initialState: Self.state()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.glossaryCandidates = { _ in nil }
            $0.meeting.findGlossaryCandidates = { _ in Self.found }
            $0.meeting.meetings = { [MeetingSummary(meta: Self.meta, hasAudio: false)] }
            $0.meeting.importGlossaryCandidates = { id, picks, scope in
                imported.setValue((id, picks, scope))
                return GlossaryImport(glossary: glossary, detail: detail)
            }
        }
        await store.send(.candidates(.opened("a", origin: .list))) {
            $0.candidates = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .list, tags: ["acme"])
        }
        await store.receive(\.candidates.cacheLoaded) { $0.candidates?.phase = .searching }
        await store.receive(\.candidates.found) {
            $0.candidates?.phase = .ready
            $0.candidates?.rows = [
                MeetingFeature.CandidateRow(wrong: "クロードコード", draft: "Claude Code", line: 3, context: "クロードコードを入れました"),
                MeetingFeature.CandidateRow(wrong: "ソランサス", draft: "Solanthus", line: 5, context: "ソランサスの件"),
            ]
        }
        await store.receive(\.meetingsLoaded)
        #expect(store.state.candidates?.picks.count == 2)
        await store.send(.candidates(.edited("クロードコード", " Claude Code CLI "))) { $0.candidates?.rows[id: "クロードコード"]?.draft = " Claude Code CLI " }
        await store.send(.candidates(.toggled("ソランサス", false))) { $0.candidates?.rows[id: "ソランサス"]?.checked = false }
        await store.send(.candidates(.scopeChanged(.tag("acme")))) { $0.candidates?.scope = .tag("acme") }
        #expect(store.state.candidates?.scopes == [.global, .tag("acme")])
        await store.send(.candidates(.importTapped)) { $0.candidates?.phase = .importing }
        await store.receive(\.candidates.imported) {
            $0.candidates = nil
            // 前の辞書が返らなければ元に戻すは付けない
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .glossaryImported(1), place: .list)
        }
        await store.receive(\.glossary.loaded) {
            $0.glossary.glossary = glossary
            $0.glossary.loaded = true
        }
        await store.receive(\.detailLoaded)
        #expect(imported.value?.0 == "a")
        #expect(imported.value?.1 == [GlossaryPick(wrong: "クロードコード", correct: "Claude Code CLI")])
        #expect(imported.value?.2 == .tag("acme"))
    }

    @Test func 正しい表記が空の行とチェックを外した行は取り込まない() {
        var sheet = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .room, phase: .ready)
        sheet.rows = [
            MeetingFeature.CandidateRow(wrong: "x", draft: "  "),
            MeetingFeature.CandidateRow(wrong: "y", draft: "Y", checked: false),
            MeetingFeature.CandidateRow(wrong: "z", draft: "Z"),
        ]
        #expect(sheet.picks == [GlossaryPick(wrong: "z", correct: "Z")])
    }

    @Test func 開き直すと残した結果を出しClaudeを呼ばない() async {
        let store = TestStore(initialState: Self.state()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.glossaryCandidates = { _ in Self.found }
        }
        await store.send(.candidates(.opened("a", origin: .room))) {
            $0.candidates = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .room, tags: ["acme"])
        }
        await store.receive(\.candidates.cacheLoaded) {
            $0.candidates?.phase = .ready
            $0.candidates?.rows = IdentifiedArray(uniqueElements: Self.found.items.map(MeetingFeature.CandidateRow.init))
        }
    }

    @Test func 今後出さないを押すと行を外して残す() async {
        var state = Self.state()
        state.candidates = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .list, phase: .ready, rows: [
            MeetingFeature.CandidateRow(wrong: "x", draft: "X"), MeetingFeature.CandidateRow(wrong: "y", draft: "Y"),
        ])
        let ignored = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.ignoreGlossaryCandidate = { word in ignored.withValue { $0.append(word) } }
        }
        await store.send(.candidates(.ignoreTapped("x"))) { $0.candidates?.rows.remove(id: "x") }
        #expect(ignored.value == ["x"])
    }

    @Test func 探せなければ理由を出し_取り込めなければ残して知らせる() async {
        struct Broken: Error {}
        let store = TestStore(initialState: Self.state()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.glossaryCandidates = { _ in nil }
            $0.meeting.findGlossaryCandidates = { _ in throw ChatFailure.claudeNotFound }
            $0.meeting.importGlossaryCandidates = { _, _, _ in throw Broken() }
        }
        await store.send(.candidates(.opened("a", origin: .list))) {
            $0.candidates = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .list, tags: ["acme"])
        }
        await store.receive(\.candidates.cacheLoaded) { $0.candidates?.phase = .searching }
        await store.receive(\.candidates.failed) {
            $0.candidates?.phase = .ready
            $0.candidates?.note = .candidatesFailedClaude
        }
        await store.send(.candidates(.edited("none", "x")))
        await store.send(.candidates(.importTapped))
        await store.send(.candidates(.cancelled)) { $0.candidates = nil }
        #expect(MeetingMessages.candidatesFailure(.stage(.timeout)) == .candidatesFailedTimeout)
        #expect(MeetingMessages.text(.candidatesFailedTimeout).contains("3 分"))
        #expect(MeetingMessages.candidatesFailure(.finalizing) == .candidatesFailedBusy)
    }

    @Test func 取り込みに失敗すると窓を残して知らせる() async {
        struct Broken: Error {}
        var state = Self.state()
        state.candidates = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .list, phase: .ready, rows: [MeetingFeature.CandidateRow(wrong: "x", draft: "X")])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.importGlossaryCandidates = { _, _, _ in throw Broken() }
        }
        await store.send(.candidates(.importTapped)) { $0.candidates?.phase = .importing }
        await store.receive(\.candidates.importFailed) {
            $0.candidates?.phase = .ready
            $0.candidates?.note = .candidatesImportFailed
        }
    }

    @Test func 確定版がある録音中でない会議だけ探せる() {
        let done = MeetingSummary(meta: Self.meta, hasAudio: false)
        #expect(MeetingDisplay.canFindCandidates(done, progress: nil, recordingID: nil))
        #expect(MeetingDisplay.canFindCandidates(done, progress: nil, recordingID: "a") == false)
        var pending = Self.meta
        pending.finalize = .pending
        #expect(MeetingDisplay.canFindCandidates(MeetingSummary(meta: pending, hasAudio: true), progress: nil, recordingID: nil) == false)
    }
}
