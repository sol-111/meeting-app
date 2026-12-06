import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

@MainActor
@Suite struct LiveChatFeatureTests {
    let meta = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))
    let scope = "a"

    func recording() -> MeetingFeature.State {
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        state.liveChatMeetingID = meta.id
        state.utterances = [
            Utterance(id: UUID(0), speaker: .me, start: 30, end: 31, text: "後に話した"),
            Utterance(id: UUID(1), speaker: .me, start: 10, end: 11, text: "先に話した"),
        ]
        return state
    }

    func answer(_ n: Int, refs: [ChatRef] = []) -> ChatTurn {
        ChatTurn(id: UUID(n), askedAt: Date(timeIntervalSince1970: Double(n)), question: "q\(n)", answer: "a\(n)", refs: refs)
    }

    @Test func 録音中は定型の問いと打った問いを今の会議に送り答えを会議中の欄に足す() async {
        let asked = LockIsolated<[(String, String)]>([])
        let first = answer(1)
        let second = answer(2)
        let replies = LockIsolated([first, second])
        let store = TestStore(initialState: recording()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.chatHistory = { _ in [] }
            $0.meeting.ask = { scope, question in
                asked.withValue { $0.append((scope, question)) }
                return replies.withValue { $0.removeFirst() }
            }
            $0.meeting.meetings = { [] }
        }
        await store.send(.chat(.appeared(scope)))
        await store.receive(\.chat.historyLoaded)
        await store.send(.chat(.inputChanged(scope, "打ちかけ"))) { $0.liveChat.input = "打ちかけ" }
        await store.send(.chat(.presetTapped(scope, .decidedSoFar))) {
            $0.chatRequests = 1
            $0.liveChat.pending = MeetingFeature.ChatQuestion(requestID: 1, text: ChatPreset.decidedSoFar.question, stage: .liveChat)
        }
        await store.receive(\.chat.answered) {
            $0.liveChat.turns = [first]
            $0.liveChat.pending = nil
        }
        await store.receive(\.meetingsLoaded)
        await store.send(.chat(.inputChanged(scope, " 次は？ "))) { $0.liveChat.input = " 次は？ " }
        await store.send(.chat(.sendTapped(scope))) {
            $0.chatRequests = 2
            $0.liveChat.pending = MeetingFeature.ChatQuestion(requestID: 2, text: "次は？", stage: .liveChat)
            $0.liveChat.input = ""
        }
        await store.receive(\.chat.answered) {
            $0.liveChat.turns = [first, second]
            $0.liveChat.pending = nil
        }
        await store.receive(\.meetingsLoaded)
        #expect(asked.value.map(\.0) == [scope, scope])
        #expect(asked.value.map(\.1) == [ChatPreset.decidedSoFar.question, "次は？"])
        #expect(store.state.rooms.isEmpty)
    }

    @Test func 待つ間は定型の問いを送らず根拠を押すと届いた順の行に印を付けしばらくしたら外す() async {
        let clock = TestClock()
        var state = recording()
        state.liveChat.pending = MeetingFeature.ChatQuestion(requestID: 1, text: "q", stage: .liveChat)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.continuousClock = clock
        }
        await store.send(.chat(.presetTapped(scope, .recentGist)))
        await store.send(.chat(.refTapped(scope, ChatRef(line: 2, start: 10, basis: .liveArrival)))) { $0.liveHighlighted = [2] }
        await store.send(.chat(.refTapped(scope, ChatRef(line: 9, start: 30, basis: ChatBasis(source: .final))))) { $0.liveHighlighted = [1] }
        await store.send(.chat(.refTapped(scope, ChatRef(line: 9, basis: .liveArrival))))
        await clock.advance(by: MeetingFeature.liveHighlightDuration)
        await store.receive(\.chat.liveHighlightExpired) { $0.liveHighlighted = [] }
    }

    func stopped(pending: MeetingFeature.ChatQuestion?) -> MeetingFeature.State {
        var state = MeetingFeature.State()
        state.liveChatMeetingID = "a"
        state.liveChat.pending = pending
        return state
    }

    @Test func 止めたあとに届いた答えは開いている会議の画面に足し録音を始め直すと欄を空にする() async {
        let question = MeetingFeature.ChatQuestion(requestID: 1, text: "q", stage: .liveChat)
        var state = stopped(pending: question)
        state.rooms = [MeetingFeature.Room(data: MeetingDetailData(meetingID: "a", lines: [], naming: .live))]
        state.rooms[id: "a"]?.chat.pending = question
        let late = answer(3, refs: [ChatRef(line: 1, start: 30, basis: .liveArrival)])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.chat(.answered(scope, requestID: 1, late))) {
            $0.liveChat.turns = [late]
            $0.liveChat.pending = nil
            $0.rooms[id: "a"]?.chat.turns = [late]
            $0.rooms[id: "a"]?.chat.pending = nil
        }
        await store.receive(\.meetingsLoaded)
        let next = MeetingMeta(id: "b", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 9))
        await store.send(.event(.started(next))) {
            $0.liveMeetingID = next.id
            $0.windowRequests = [next.id]
            $0.phase = .recording(next)
            $0.liveChat = MeetingFeature.ChatPanel()
            $0.liveChatMeetingID = nil
        }
        await store.receive(\.meetingsLoaded)
    }

    @Test func 止めたあとに開いた会議の画面は待っている会議中の問いを出し失敗したら問いを欄に戻す() async {
        let question = MeetingFeature.ChatQuestion(requestID: 4, text: "決まったことは？", stage: .liveChat)
        let data = MeetingDetailData(meetingID: "a", lines: [], naming: .live)
        let store = TestStore(initialState: stopped(pending: question)) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { _ in data }
        }
        await store.send(.openTapped("a")) {
            $0.rooms.append(MeetingFeature.Room(id: "a"))
            $0.windowRequests.append("a")
        }
        await store.receive(\.detailLoaded) {
            $0.rooms[id: "a"] = MeetingFeature.Room(data: data)
            $0.rooms[id: "a"]?.chat.pending = question
        }
        await store.send(.chat(.sendTapped(scope)))
        await store.send(.chat(.failed(scope, requestID: 4, .stage(.timeout)))) {
            $0.liveChat.pending = nil
            $0.liveChat.input = "決まったことは？"
            $0.liveChat.note = .liveChatFailedTimeout
            $0.rooms[id: "a"]?.chat.pending = nil
            $0.rooms[id: "a"]?.chat.input = "決まったことは？"
            $0.rooms[id: "a"]?.chat.note = .liveChatFailedTimeout
        }
    }

    @Test func ほかの問いの答えと失敗は待っている問いを消さず打ちかけの問いも消さない() async {
        var state = stopped(pending: nil)
        state.rooms = [MeetingFeature.Room(data: MeetingDetailData(meetingID: "a", lines: [], naming: .live))]
        state.rooms[id: "a"]?.chat.pending = MeetingFeature.ChatQuestion(requestID: 2, text: "後の問い")
        state.rooms[id: "a"]?.chat.input = "打ちかけ"
        let late = answer(5)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        await store.send(.chat(.answered(scope, requestID: 1, late))) {
            $0.liveChat.turns = [late]
            $0.rooms[id: "a"]?.chat.turns = [late]
        }
        await store.receive(\.meetingsLoaded)
        await store.send(.chat(.failed(scope, requestID: 1, .stage(.budget))))
        await store.send(.chat(.failed(scope, requestID: 2, .stage(.budget)))) {
            $0.rooms[id: "a"]?.chat.pending = nil
            $0.rooms[id: "a"]?.chat.note = .chatFailedLimit
        }
    }

    @Test func 定型の問いの文言() {
        #expect(ChatPreset.presets(for: .live).map(MeetingMessages.chatPreset) == [
            .chatPresetCurrentTopic, .chatPresetDecided, .chatPresetWhoDoesWhat, .chatPresetRecentGist,
        ])
        #expect(ChatPreset.presets(for: .meeting).map(MeetingMessages.chatPreset) == [
            .chatPresetDecisions, .chatPresetBeforeNext, .chatPresetOpenQuestions,
        ])
        #expect([MeetingText.chatPresetDecisions, .chatPresetBeforeNext, .chatPresetOpenQuestions].map(\.text) == ["決定事項", "次回タスク", "不明点"])
        #expect(ChatPreset.decided.question.contains("行番号") && ChatPreset.openQuestions.question.contains("不明点"))
        #expect(MeetingText.liveChatNotice.text.contains("Claude"))
    }
}
