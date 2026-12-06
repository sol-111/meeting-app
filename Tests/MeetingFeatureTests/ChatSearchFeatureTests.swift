import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private struct Boom: Error {}

private let at = Date(timeIntervalSince1970: 1_800_000_000)

private func data(_ id: String) -> MeetingDetailData {
    MeetingDetailData(meetingID: id, lines: LineNumbering.numbered([
        Utterance(id: UUID(0), speaker: .me, start: 1, end: 2, text: "始めます"),
        Utterance(id: UUID(1), speaker: .me, start: 65, end: 70, text: "見積もりを出します"),
    ]), naming: .final)
}

private func hit(_ id: String, line: Int? = 2) -> MeetingSearchHit {
    MeetingSearchHit(meetingID: id, startedAt: at, title: "定例", snippets: [SearchSnippet(text: "見積もり", line: line)])
}

private func turn(_ n: Int, refs: [ChatRef] = []) -> ChatTurn {
    ChatTurn(id: UUID(n), askedAt: at, question: "q\(n)", answer: "a\(n)", refs: refs)
}

@MainActor
@Suite struct ChatSearchFeatureTests {
    @Test func 打つと少し待って探し絞り込みはすぐ探し古い結果は使わない() async {
        let asked = LockIsolated<[MeetingSearchQuery]>([])
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.meeting.search = { query in
                asked.withValue { $0.append(query) }
                return [hit("a")]
            }
        }
        await store.send(.search(.textChanged("見積"))) {
            $0.search.text = "見積"
            $0.search.searching = true
        }
        await store.receive(\.search.loaded) {
            $0.search.results = [hit("a")]
            $0.search.searching = false
        }
        await store.send(.search(.tagChanged("定例"))) {
            $0.search.tag = "定例"
            $0.search.searching = true
        }
        await store.receive(\.search.loaded) { $0.search.searching = false }
        await store.send(.search(.periodChanged(.week))) {
            $0.search.period = .week
            $0.search.searching = true
        }
        await store.receive(\.search.loaded) { $0.search.searching = false }
        #expect(asked.value.last == MeetingSearchQuery(text: "見積", tag: "定例", period: .week))
        // 打ち直す前の結果は使わない
        await store.send(.search(.loaded(MeetingSearchQuery(text: "古い"), [])))
        // 消した会議は結果から外す
        await store.send(.meetingsLoaded([])) { $0.search.results = [] }
        await store.send(.search(.cleared)) { $0.search = MeetingFeature.Search() }
    }

    @Test func 語も絞り込みも無くなれば結果を空にする() async {
        var state = MeetingFeature.State()
        state.search = MeetingFeature.Search(text: "x", results: [hit("a")], searching: true)
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.search(.textChanged(" "))) {
            $0.search.text = " "
            $0.search.results = []
            $0.search.searching = false
        }
    }

    @Test func 結果を押すとその会議を開いて行に印を付ける() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in data(id) }
        }
        await store.send(.search(.resultTapped("a", line: 2))) {
            $0.rooms.append(MeetingFeature.Room(id: "a", pendingLine: ChatRef(meetingID: "a", line: 2)))
            $0.windowRequests.append("a")
        }
        await store.receive(\.detailLoaded) {
            $0.rooms[id: "a"] = MeetingFeature.Room(data: data("a"), highlighted: [2])
        }
        // 開いている会議なら読み直さずに印を動かす。無い行は動かさない
        await store.send(.search(.resultTapped("a", line: 1))) { $0.rooms[id: "a"]?.highlighted = [1] }
        await store.send(.search(.resultTapped("a", line: 9)))
        await store.send(.search(.resultTapped("a", line: nil)))
        // 無い行で開いたら印を付けない
        await store.send(.search(.resultTapped("b", line: 9))) {
            $0.rooms.append(MeetingFeature.Room(id: "b", pendingLine: ChatRef(meetingID: "b", line: 9)))
            $0.windowRequests.append("b")
        }
        await store.receive(\.detailLoaded) {
            $0.rooms[id: "b"] = MeetingFeature.Room(data: data("b"))
        }
        await store.send(.search(.resultTapped("c", line: nil))) {
            $0.rooms.append(MeetingFeature.Room(id: "c"))
            $0.windowRequests.append("c")
        }
        await store.receive(\.detailLoaded) { $0.rooms[id: "c"] = MeetingFeature.Room(data: data("c")) }
    }

    @Test func 録音中の会議は結果から録音中の窓を開き確定版を読まない() async {
        var state = MeetingFeature.State()
        state.phase = .recording(MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: at))
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.search(.resultTapped("a", line: 1))) { $0.windowRequests = ["a"] }
        await store.send(.roomOpened("a")) { $0.rooms = [MeetingFeature.Room(id: "a")] }
    }

    @Test func 会議の画面で質問し答えを足して根拠の行へ動き一覧を読み直す() async {
        let asked = LockIsolated<[(String, String)]>([])
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a"))]
        state.search.text = "見積"
        let answer = turn(2, refs: [ChatRef(line: 2)])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.chatHistory = { _ in [turn(1)] }
            $0.meeting.ask = { scope, question in
                asked.withValue { $0.append((scope, question)) }
                return answer
            }
            $0.meeting.meetings = { [] }
        }
        let scope = "a"
        await store.send(.chat(.appeared(scope)))
        await store.receive(\.chat.historyLoaded) { $0.rooms[id: "a"]?.chat.turns = [turn(1)] }
        // 空の問いは送らない
        await store.send(.chat(.sendTapped(scope)))
        await store.send(.chat(.inputChanged(scope, " いつ？ "))) { $0.rooms[id: "a"]?.chat.input = " いつ？ " }
        await store.send(.chat(.sendTapped(scope))) {
            $0.chatRequests = 1
            $0.rooms[id: "a"]?.chat.pending = MeetingFeature.ChatQuestion(requestID: 1, text: "いつ？")
            $0.rooms[id: "a"]?.chat.input = ""
        }
        await store.receive(\.chat.answered) {
            $0.rooms[id: "a"]?.chat.turns.append(answer)
            $0.rooms[id: "a"]?.chat.pending = nil
        }
        await store.receive(\.meetingsLoaded)
        #expect(asked.value.first?.0 == scope)
        #expect(asked.value.first?.1 == "いつ？")

        await store.send(.chat(.refTapped(scope, ChatRef(line: 2)))) { $0.rooms[id: "a"]?.highlighted = [2] }
        await store.send(.chat(.refTapped(scope, ChatRef(line: 9))))
        await store.send(.chat(.refTapped(scope, ChatRef(line: nil))))
        await store.send(.chat(.refTapped("b", ChatRef(line: 1))))
        // 閉じたあとに届いた答えは捨てる
        await store.send(.roomClosed("a")) {
            $0.rooms = []
        }
        await store.send(.chat(.answered(scope, requestID: 1, answer)))
        await store.receive(\.meetingsLoaded)
        await store.send(.chat(.inputChanged(scope, "x")))
    }

    @Test func 答えられなければ問いを欄に戻して理由を出す() async {
        let failure = LockIsolated<(any Error)?>(ChatFailure.meetingBudget)
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a"))]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.ask = { _, _ in
                if let error = failure.value { throw error }
                return turn(1)
            }
        }
        let scope = "a"
        await store.send(.chat(.inputChanged(scope, "q"))) { $0.rooms[id: "a"]?.chat.input = "q" }
        await store.send(.chat(.sendTapped(scope))) {
            $0.chatRequests = 1
            $0.rooms[id: "a"]?.chat.pending = MeetingFeature.ChatQuestion(requestID: 1, text: "q")
            $0.rooms[id: "a"]?.chat.input = ""
        }
        await store.receive(\.chat.failed) {
            $0.rooms[id: "a"]?.chat.input = "q"
            $0.rooms[id: "a"]?.chat.pending = nil
            $0.rooms[id: "a"]?.chat.note = .chatFailedBudget
        }
        failure.setValue(Boom())
        await store.send(.chat(.sendTapped(scope))) {
            $0.chatRequests = 2
            $0.rooms[id: "a"]?.chat.pending = MeetingFeature.ChatQuestion(requestID: 2, text: "q")
            $0.rooms[id: "a"]?.chat.input = ""
            $0.rooms[id: "a"]?.chat.note = nil
        }
        await store.receive(\.chat.failed) {
            $0.rooms[id: "a"]?.chat.input = "q"
            $0.rooms[id: "a"]?.chat.pending = nil
            $0.rooms[id: "a"]?.chat.note = .chatFailedStage
        }
    }

    @Test func 履歴は確かめてから消し失敗は理由を出す() async {
        let failure = LockIsolated<(any Error)?>(nil)
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a"))]
        state.rooms[id: "a"]?.chat.turns = [turn(1)]
        state.rooms[id: "a"]?.chat.note = .chatFailedStage
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.clearChat = { _ in
                if let error = failure.value { throw error }
            }
        }
        await store.send(.chat(.clearTapped("a"))) { $0.rooms[id: "a"]?.chat.confirmClear = true }
        await store.send(.chat(.clearCancelled("a"))) { $0.rooms[id: "a"]?.chat.confirmClear = false }
        await store.send(.chat(.clearTapped("a"))) { $0.rooms[id: "a"]?.chat.confirmClear = true }
        await store.send(.chat(.clearConfirmed("a"))) { $0.rooms[id: "a"]?.chat.confirmClear = false }
        await store.receive(\.chat.cleared) {
            $0.rooms[id: "a"]?.chat.turns = []
            $0.rooms[id: "a"]?.chat.note = nil
        }
        failure.setValue(ChatFailure.running)
        await store.send(.chat(.clearConfirmed("a")))
        await store.receive(\.chat.clearFailed) { $0.rooms[id: "a"]?.chat.note = .chatFailedRunning }
        failure.setValue(Boom())
        await store.send(.chat(.clearConfirmed("a")))
        await store.receive(\.chat.clearFailed) { $0.rooms[id: "a"]?.chat.note = .chatFailedStage }
    }

    @Test func 理由と期間の文言() {
        let cases: [(ChatFailure?, MeetingText)] = [
            (.emptyQuestion, .chatFailedEmptyQuestion), (.notFound, .chatFailedNotFound), (.stopping, .chatFailedStopping),
            (.running, .chatFailedRunning), (.claudeNotFound, .chatFailedClaude), (.emptyTranscript, .chatFailedEmpty),
            (.meetingBudget, .chatFailedBudget), (.write, .chatFailedWrite),
            (.interrupted, .chatFailedInterrupted), (.stage(.budget), .chatFailedLimit), (.stage(.maxTurns), .chatFailedLimit),
            (.stage(.timeout), .chatFailedTimeout), (.stage(.unreadableReply), .chatFailedReply), (.stage(.launch), .chatFailedStage), (nil, .chatFailedStage),
        ]
        for (failure, text) in cases { #expect(MeetingMessages.chatFailure(failure) == text) }
        #expect(MeetingMessages.chatFailure(.finalizing) == .chatFailedFinalizing)
        #expect(MeetingMessages.chatFailure(.stage(.budget), stage: .liveChat) == .liveChatFailedLimit)
        #expect(MeetingMessages.chatFailure(.stage(.timeout), stage: .liveChat) == .liveChatFailedTimeout)
        #expect(MeetingMessages.chatFailure(.meetingBudget, stage: .liveChat) == .chatFailedBudget)
        #expect(MeetingMessages.text(.chatFailedLimit) == "質問が 1 回の上限に達して止まりました")
        #expect(MeetingMessages.text(.chatFailedTimeout) == "答えが時間の上限（5 分）までに返りませんでした")
        #expect(MeetingMessages.text(.liveChatFailedLimit) == "会議中の質問が 1 回の上限に達して止まりました")
        #expect(MeetingMessages.text(.liveChatFailedTimeout) == "会議中の質問の答えが時間の上限（2 分）までに返りませんでした")
        #expect(MeetingMessages.text(.liveChatNotice) == "質問すると、ここまでの文字起こしを Claude（Opus）へ送ります")
        #expect(MeetingMessages.text(.chatRunning) == MeetingText.chatRunning.text)
        #expect(SearchPeriod.allCases.map(MeetingMessages.searchPeriod) == [.searchPeriodAll, .searchPeriodWeek, .searchPeriodMonth, .searchPeriodQuarter, .searchPeriodYear])
        #expect(MeetingFeature.ChatPanel(input: "x").canSend)
        #expect(MeetingFeature.ChatPanel(input: "x", pending: MeetingFeature.ChatQuestion(requestID: 1, text: "y")).canSend == false)
    }
}
