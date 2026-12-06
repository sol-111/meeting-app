import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct TranscriptEditFeatureTests {
    let remote1 = SpeakerLabel(channel: .remote, number: 1)
    let remote2 = SpeakerLabel(channel: .remote, number: 2)

    var lines: [NumberedLine] {
        LineNumbering.numbered([
            Utterance(id: UUID(0), speaker: .me, start: 1, end: 2, text: "始めます"),
            Utterance(id: UUID(1), speaker: remote1, start: 3, end: 4, text: "どーも"),
            Utterance(id: UUID(2), speaker: remote2, start: 5, end: 6, text: "よろしく"),
        ])
    }

    var data: MeetingDetailData { MeetingDetailData(meetingID: "a", lines: lines, naming: .final) }

    @Test func 行を直して保存すると直した文字起こしに替え下書きを閉じる() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data)]
        var saved = data
        saved.editedLines = [UUID(1)]
        let changes = LockIsolated<[TranscriptChange]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: { [saved] in
            $0.meeting.editTranscript = { _, change in
                changes.withValue { $0.append(change) }
                return saved
            }
        }
        await store.send(.room("a", .transcript(.lineEditTapped(UUID(9)))))
        await store.send(.room("a", .transcript(.lineEditTapped(UUID(1))))) { $0.rooms[id: "a"]?.lineDraft = LineDraft(lineID: UUID(1), text: "どーも") }
        await store.send(.room("a", .transcript(.lineTextChanged("どうも")))) { $0.rooms[id: "a"]?.lineDraft?.text = "どうも" }
        await store.send(.room("a", .transcript(.lineEditSaveTapped)))
        await store.receive(\.room) {
            $0.rooms[id: "a"]?.data = saved
            $0.rooms[id: "a"]?.lineDraft = nil
        }
        await store.send(.room("a", .transcript(.speakerChosen(UUID(2), remote1))))
        await store.receive(\.room)
        await store.send(.room("a", .transcript(.lineReverted(UUID(1)))))
        await store.receive(\.room)
        #expect(changes.value == [.text(UUID(1), "どうも"), .speaker(UUID(2), remote1), .revert(UUID(1))])
        await store.send(.room("a", .transcript(.lineEditTapped(UUID(0))))) { $0.rooms[id: "a"]?.lineDraft = LineDraft(lineID: UUID(0), text: "始めます") }
        await store.send(.room("a", .transcript(.lineEditCancelled))) { $0.rooms[id: "a"]?.lineDraft = nil }
    }

    @Test func まとめるは両方選ぶまで送らず経路の違う残す話者は外す() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data)]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.editTranscript = { _, _ in throw TranscriptEditRefusal.busy }
        }
        await store.send(.room("a", .transcript(.mergeTapped))) { $0.rooms[id: "a"]?.merge = MergeDraft() }
        await store.send(.room("a", .transcript(.mergeConfirmed)))
        await store.send(.room("a", .transcript(.mergeIntoChanged(.me)))) { $0.rooms[id: "a"]?.merge?.into = .me }
        await store.send(.room("a", .transcript(.mergeFromChanged(remote2)))) {
            $0.rooms[id: "a"]?.merge?.from = self.remote2
            $0.rooms[id: "a"]?.merge?.into = nil
        }
        await store.send(.room("a", .transcript(.mergeIntoChanged(remote1)))) { $0.rooms[id: "a"]?.merge?.into = self.remote1 }
        await store.send(.room("a", .transcript(.mergeConfirmed)))
        await store.receive(\.room) { $0.banner = .transcriptEditBusy }
        await store.send(.room("a", .transcript(.mergeCancelled))) { $0.rooms[id: "a"]?.merge = nil }
    }

    @Test func 断りの文と話者の一覧() {
        #expect(TranscriptEditDisplay.refusal(.notFound) == .transcriptEditNotFound)
        #expect(TranscriptEditDisplay.refusal(.unreadable) == .transcriptEditUnreadable)
        #expect(TranscriptEditDisplay.refusal(.rejected(.emptyText)) == .transcriptEditEmpty)
        #expect(TranscriptEditDisplay.refusal(.rejected(.tooLong)) == .transcriptEditTooLong)
        #expect(TranscriptEditDisplay.refusal(.rejected(.sameSpeaker)) == .transcriptEditSpeaker)
        #expect(TranscriptEditDisplay.refusal(.write) == .transcriptEditFailed)
        #expect(TranscriptEditDisplay.refusal(nil) == .transcriptEditFailed)
        #expect(TranscriptEditDisplay.speakers(lines) == [remote1, remote2])
        #expect(TranscriptEditDisplay.speakers(lines, channel: .me) == [.me])
        #expect(MergeDraft(from: remote1, into: remote1).change == nil)
        #expect(MergeDraft(from: remote1, into: .me).change == nil)
        #expect(MergeDraft(from: remote2, into: remote1).change == .merge(from: remote2, into: remote1))
        #expect(MeetingNextStep.for(.transcriptEditBusy) == .openGuide(.speakers))
    }

}
