import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

/// 横断検索（Claude は使わない）と、会議ごとの質問（Ask）
extension MeetingFeature {
    static let chatLog = AppLog.logger("MeetingFeature")
    /// 打ち終わるのを待つ時間（打つたびに探さない）
    static let searchDebounce: Duration = .milliseconds(250)
    /// 録音中の Ask の根拠の行を光らせておく時間
    static let liveHighlightDuration: Duration = .seconds(8)

    /// 会議の一覧の上の検索の欄
    public struct Search: Equatable, Sendable {
        public var text = ""
        public var tag: String?
        public var period: SearchPeriod = .all
        public var results: [MeetingSearchHit] = []
        /// 探している途中
        public var searching = false

        public init(text: String = "", tag: String? = nil, period: SearchPeriod = .all, results: [MeetingSearchHit] = [], searching: Bool = false) {
            self.text = text
            self.tag = tag
            self.period = period
            self.results = results
            self.searching = searching
        }

        public var query: MeetingSearchQuery { MeetingSearchQuery(text: text, tag: tag, period: period) }
    }

    public struct ChatQuestion: Equatable, Sendable {
        public var requestID: Int
        public var text: String
        public var stage: AdvisorStage

        public init(requestID: Int, text: String, stage: AdvisorStage = .chat) {
            self.requestID = requestID
            self.text = text
            self.stage = stage
        }
    }

    /// 質問の欄（会議の画面の右）
    public struct ChatPanel: Equatable, Sendable {
        public var turns: [ChatTurn] = []
        public var input = ""
        /// 答えを待っている問い
        public var pending: ChatQuestion?
        /// 答えられなかった理由（次に答えが来れば消す）
        public var note: MeetingText?
        /// 「履歴を消しますか」
        public var confirmClear = false

        public init(turns: [ChatTurn] = [], input: String = "", pending: ChatQuestion? = nil, note: MeetingText? = nil, confirmClear: Bool = false) {
            self.turns = turns
            self.input = input
            self.pending = pending
            self.note = note
            self.confirmClear = confirmClear
        }

        public var canSend: Bool { pending == nil && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    @CasePathable
    public enum SearchAction: Sendable {
        case textChanged(String)
        case tagChanged(String?)
        case periodChanged(SearchPeriod)
        case cleared
        case loaded(MeetingSearchQuery, [MeetingSearchHit])
        /// 結果を押した（当たった行があればその行を開く）
        case resultTapped(String, line: Int?)
    }

    @CasePathable
    public enum ChatAction: Sendable {
        /// 欄が出た（履歴を読む）
        case appeared(String)
        case historyLoaded(String, [ChatTurn])
        case inputChanged(String, String)
        case sendTapped(String)
        case answered(String, requestID: Int, ChatTurn)
        case failed(String, requestID: Int, ChatFailure?)
        case clearTapped(String)
        case clearCancelled(String)
        case clearConfirmed(String)
        case cleared(String)
        case clearFailed(String, ChatFailure?)
        case refTapped(String, ChatRef)
        case presetTapped(String, ChatPreset)
        case liveHighlightExpired([Int])
    }

    func search(_ action: SearchAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .textChanged(text):
            state.search.text = text
            return runSearch(&state, debounce: true)

        case let .tagChanged(tag):
            state.search.tag = tag
            return runSearch(&state, debounce: false)

        case let .periodChanged(period):
            state.search.period = period
            return runSearch(&state, debounce: false)

        case .cleared:
            state.search = Search()
            return .cancel(id: CancelID.search)

        case let .loaded(query, hits):
            // 打ち直したあとに古い結果が来ても使わない
            guard query == state.search.query else { return .none }
            state.search.results = hits
            state.search.searching = false
            return .none

        case let .resultTapped(id, line):
            return open(id, ref: line.map { ChatRef(meetingID: id, line: $0) }, &state)
        }
    }

    private func runSearch(_ state: inout State, debounce: Bool) -> Effect<Action> {
        let query = state.search.query
        guard !query.isEmpty else {
            state.search.results = []
            state.search.searching = false
            return .cancel(id: CancelID.search)
        }
        state.search.searching = true
        return .run { [meeting, clock] send in
            if debounce { try await clock.sleep(for: Self.searchDebounce) }
            await send(.search(.loaded(query, await meeting.search(query))))
        }
        .cancellable(id: CancelID.search, cancelInFlight: true)
    }

    func open(_ id: String, ref: ChatRef?, _ state: inout State) -> Effect<Action> {
        guard state.showsLive(id) else { return openRoom(id, ref: ref, &state) }
        if !state.windowRequests.contains(id) { state.windowRequests.append(id) }
        return .none
    }

    func chat(_ action: ChatAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .appeared(scope):
            return .run { [meeting] send in
                await send(.chat(.historyLoaded(scope, await meeting.chatHistory(scope))))
            }

        case let .historyLoaded(scope, turns):
            // 読む間に届いた答えを落とさず、読んだ履歴に入っていても 2 度並べない
            update(scope, &state) { $0.turns = ChatLog.merged($0.turns, turns) }
            return .none

        case let .inputChanged(scope, text):
            update(scope, &state) { $0.input = text }
            return .none

        case let .presetTapped(scope, preset):
            guard let panel = panel(scope, state), panel.pending == nil else { return .none }
            return send(scope, question: preset.question, &state)

        case let .sendTapped(scope):
            guard let panel = panel(scope, state), panel.canSend else { return .none }
            return send(scope, question: panel.input.trimmingCharacters(in: .whitespacesAndNewlines), &state)

        case let .answered(scope, requestID, turn):
            update(scope, &state) {
                $0.turns = ChatLog.merged($0.turns, [turn])
                guard $0.pending?.requestID == requestID else { return }
                $0.pending = nil
                $0.note = nil
            }
            // 会議の費用が増えたので一覧を読み直す
            return reload()

        case let .failed(scope, requestID, failure):
            update(scope, &state) {
                guard let question = $0.pending, question.requestID == requestID else { return }
                if $0.input.isEmpty { $0.input = question.text }
                $0.pending = nil
                $0.note = MeetingMessages.chatFailure(failure, stage: question.stage)
            }
            return .none

        case let .clearTapped(scope):
            update(scope, &state) { $0.confirmClear = true }
            return .none

        case let .clearCancelled(scope):
            update(scope, &state) { $0.confirmClear = false }
            return .none

        case let .clearConfirmed(scope):
            update(scope, &state) { $0.confirmClear = false }
            return .run { [meeting] send in
                do {
                    try await meeting.clearChat(scope)
                    await send(.chat(.cleared(scope)))
                } catch let failure as ChatFailure {
                    await send(.chat(.clearFailed(scope, failure)))
                } catch {
                    Self.chatLog.error("質問の履歴を消せません: \(String(describing: type(of: error)), privacy: .public)")
                    await send(.chat(.clearFailed(scope, nil)))
                }
            }

        case let .cleared(scope):
            update(scope, &state) {
                $0.turns = []
                $0.note = nil
            }
            return .none

        case let .clearFailed(scope, failure):
            update(scope, &state) { $0.note = MeetingMessages.chatFailure(failure) }
            return .none

        case let .refTapped(id, ref):
            if id == state.recordingID {
                guard let line = ref.line(in: state.liveLines, basis: .liveArrival) else { return .none }
                state.liveHighlighted = [line]
                return .run { [clock] send in
                    try await clock.sleep(for: Self.liveHighlightDuration)
                    await send(.chat(.liveHighlightExpired([line])))
                }
                .cancellable(id: CancelID.liveHighlight, cancelInFlight: true)
            }
            guard let data = state.rooms[id: id]?.data, let line = ref.line(in: data.lines, basis: data.chatBasis) else { return .none }
            state.rooms[id: id]?.highlighted = [line]
            return .none

        case let .liveHighlightExpired(lines):
            if state.liveHighlighted == lines { state.liveHighlighted = [] }
            return .none
        }
    }

    private func send(_ scope: String, question: String, _ state: inout State) -> Effect<Action> {
        state.chatRequests += 1
        let requestID = state.chatRequests
        var stage = AdvisorStage.chat
        if scope == state.recordingID {
            stage = .liveChat
            state.liveChatMeetingID = scope
        }
        update(scope, &state) {
            $0.pending = ChatQuestion(requestID: requestID, text: question, stage: stage)
            $0.input = $0.input.trimmingCharacters(in: .whitespacesAndNewlines) == question ? "" : $0.input
            $0.note = nil
        }
        return .run { [meeting] send in
            do {
                await send(.chat(.answered(scope, requestID: requestID, try await meeting.ask(scope, question))))
            } catch let failure as ChatFailure {
                await send(.chat(.failed(scope, requestID: requestID, failure)))
            } catch {
                Self.chatLog.error("質問に答えられません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.chat(.failed(scope, requestID: requestID, nil)))
            }
        }
    }

    func panel(_ id: String, _ state: State) -> ChatPanel? {
        id == state.recordingID ? state.liveChat : state.rooms[id: id]?.chat
    }

    private func update(_ id: String, _ state: inout State, _ change: (inout ChatPanel) -> Void) {
        if id == state.recordingID || id == state.liveChatMeetingID { change(&state.liveChat) }
        guard var panel = state.rooms[id: id]?.chat else { return }
        change(&panel)
        state.rooms[id: id]?.chat = panel
    }
}
