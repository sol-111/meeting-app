import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private struct Broken: Error {}

@MainActor
@Suite struct MeetingToastTests {
    static let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web, tags: ["acme"]), startedAt: Date(timeIntervalSince1970: 0), finalize: .done)

    @Test func 知らせは置き換わり_古い知らせを閉じても今の知らせは残る() async {
        let store = TestStore(initialState: MeetingFeature.State()) { MeetingFeature() }
        await store.send(.toast(.shown(.copiedTranscript, .room("a")))) {
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .copiedTranscript, place: .room("a"))
        }
        await store.send(.toast(.shown(.copiedLine(12), .room("a")))) {
            $0.toastSerial = 2
            $0.toast = MeetingToast(id: 2, message: .copiedLine(12), place: .room("a"))
        }
        await store.send(.toast(.dismissed(1)))
        // 元に戻すの無い知らせでは何もしない
        await store.send(.toast(.undoTapped(2)))
        await store.send(.toast(.dismissed(2))) { $0.toast = nil }
    }

    @Test func 会議の窓で取り込むと元に戻す付きで知らせ_戻すと足した形を外して当て直す() async {
        let previous = Glossary(global: [GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])])
        let imported = Glossary(global: [GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])], tags: ["acme": [GlossaryEntry(term: "Claude Code", variants: ["クロードコード"])]])
        let fixed = MeetingDetailData(meetingID: "a", lines: [], naming: .final, editedLines: [UUID(1)])
        let reverted = MeetingDetailData(meetingID: "a", lines: [], naming: .final)
        let reverts = LockIsolated<[String]>([])
        var state = MeetingFeature.State()
        state.meetings = [MeetingSummary(meta: Self.meta, hasAudio: false)]
        state.rooms = [MeetingFeature.Room(data: MeetingDetailData(meetingID: "a", lines: [], naming: .final))]
        var sheet = MeetingFeature.CandidatesSheet(meetingID: "a", origin: .room, tags: ["acme"])
        sheet.phase = .ready
        sheet.scope = .tag("acme")
        sheet.rows = [MeetingFeature.CandidateRow(wrong: "クロードコード", draft: "Claude Code", line: 3, context: "")]
        state.candidates = sheet
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.importGlossaryCandidates = { _, _, _ in GlossaryImport(glossary: imported, detail: fixed, previous: previous) }
            $0.meeting.revertGlossaryImport = { id, picks, scope, before in
                reverts.withValue { $0.append("\(id) \(picks.map(\.wrong)) \(scope) \(before == previous)") }
                return GlossaryImport(glossary: previous, detail: reverted)
            }
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.candidates(.importTapped))
        let undo = MeetingToast.Undo.glossaryImport(
            meetingID: "a", picks: [GlossaryPick(wrong: "クロードコード", correct: "Claude Code")], scope: .tag("acme"), previous: previous
        )
        await store.receive(\.candidates.imported) {
            $0.candidates = nil
            $0.toastSerial = 1
            $0.toast = MeetingToast(id: 1, message: .glossaryImported(1), place: .room("a"), undo: undo)
        }
        await store.receive(\.glossary.loaded) { $0.glossary.glossary = imported }
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"]?.data = fixed }

        await store.send(.toast(.undoTapped(1))) { $0.toast = nil }
        await store.receive(\.toast.importReverted) {
            $0.toastSerial = 2
            $0.toast = MeetingToast(id: 2, message: .glossaryImportReverted, place: .room("a"))
        }
        await store.receive(\.glossary.loaded) { $0.glossary.glossary = previous }
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"]?.data = reverted }
        #expect(reverts.value == ["a [\"クロードコード\"] tag(\"acme\") true"])
        // 戻したあとは、もう一度は戻さない
        await store.send(.toast(.undoTapped(1)))
        await store.finish()
        #expect(reverts.value.count == 1)
    }

    @Test func 元に戻せなければ帯で知らせる() async {
        var state = MeetingFeature.State()
        state.toastSerial = 3
        state.toast = MeetingToast(
            id: 3, message: .glossaryImported(1), place: .list,
            undo: .glossaryImport(meetingID: "a", picks: [], scope: .global, previous: Glossary())
        )
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.revertGlossaryImport = { _, _, _, _ in throw Broken() }
        }
        await store.send(.toast(.undoTapped(3))) { $0.toast = nil }
        await store.receive(\.toast.undoFailed) { $0.banner = .undoFailed }
    }

    @Test func 知らせの字() {
        #expect(MeetingMessages.toast(.copiedLine(12)) == "#12 の発言をコピーしました")
        #expect(MeetingMessages.toast(.glossaryImported(3)) == "辞書に3語を取り込み、文字起こしを直しました")
        #expect(MeetingMessages.toast(.trashed("週次定例")).hasPrefix("「週次定例」をゴミ箱に移しました"))
        #expect(GlossaryLabels.toast(.moved("Claude", .tag("acme"))) == "「Claude」の効く範囲を「acme」にしました")
        #expect(GlossaryLabels.toast(.moved("Claude", .global)) == "「Claude」の効く範囲を「全体」にしました")
    }
}
