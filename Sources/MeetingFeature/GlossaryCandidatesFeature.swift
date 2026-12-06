import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

/// 誤りの候補（押したときだけ Claude（Haiku）が文字起こしを読み、辞書に入れる語を出す）
extension MeetingFeature {
    static let candidatesLog = AppLog.logger("MeetingFeature")

    /// 候補の 1 行（左が文字起こしの表記、右が直せる正しい表記）
    public struct CandidateRow: Equatable, Sendable, Identifiable {
        public var wrong: String
        public var draft: String
        public var checked: Bool
        public var line: Int?
        public var context: String

        public var id: String { wrong }

        public init(wrong: String, draft: String, checked: Bool = true, line: Int? = nil, context: String = "") {
            self.wrong = wrong
            self.draft = draft
            self.checked = checked
            self.line = line
            self.context = context
        }

        public init(_ candidate: GlossaryCandidate) {
            self.init(wrong: candidate.wrong, draft: candidate.correct, line: candidate.lines.first, context: candidate.context)
        }
    }

    /// 誤りの候補の窓
    public struct CandidatesSheet: Equatable, Sendable {
        /// どの窓で開いたか（一覧の窓か、会議の窓か）
        public enum Origin: Equatable, Sendable {
            case list
            case room
        }

        public enum Phase: Equatable, Sendable {
            /// 残した結果を読んでいる（Claude は呼ばない）
            case checking
            /// Claude が読んでいる
            case searching
            case ready
            case importing
        }

        public var meetingID: String
        public var origin: Origin
        public var tags: [String]
        public var phase: Phase
        public var rows: IdentifiedArrayOf<CandidateRow>
        public var scope: GlossaryScope
        public var note: MeetingText?

        public init(
            meetingID: String, origin: Origin, tags: [String] = [], phase: Phase = .checking,
            rows: IdentifiedArrayOf<CandidateRow> = [], scope: GlossaryScope = .global, note: MeetingText? = nil
        ) {
            self.meetingID = meetingID
            self.origin = origin
            self.tags = tags
            self.phase = phase
            self.rows = rows
            self.scope = scope
            self.note = note
        }

        /// 取り込む語（チェックがあり、正しい表記が空でない行）
        public var picks: [GlossaryPick] {
            rows.filter(\.checked).compactMap { row in
                Glossary.normalizeWord(row.draft).map { GlossaryPick(wrong: row.wrong, correct: $0) }
            }
        }

        public var scopes: [GlossaryScope] { [.global] + tags.map(GlossaryScope.tag) }
    }

    @CasePathable
    public enum CandidatesAction: Sendable {
        case opened(String, origin: CandidatesSheet.Origin)
        case cacheLoaded(String, GlossaryCandidateSet?)
        case rerunTapped
        case found(String, GlossaryCandidateSet)
        case failed(String, ChatFailure?)
        case toggled(String, Bool)
        case edited(String, String)
        case scopeChanged(GlossaryScope)
        case ignoreTapped(String)
        case ignoreFailed(String)
        case lineTapped(String)
        case importTapped
        case imported(String, GlossaryImport)
        case importFailed(String)
        case cancelled
    }

    func candidates(_ action: CandidatesAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .opened(id, origin):
            guard state.candidates?.meetingID != id else {
                state.candidates?.origin = origin
                return .none
            }
            let tags = state.meetings.first { $0.id == id }?.meta.setup.tags ?? []
            state.candidates = CandidatesSheet(meetingID: id, origin: origin, tags: tags)
            return .run { [meeting] send in
                await send(.candidates(.cacheLoaded(id, await meeting.glossaryCandidates(id))))
            }

        case let .cacheLoaded(id, cached):
            guard state.candidates?.meetingID == id, state.candidates?.phase == .checking else { return .none }
            guard let cached else { return find(id, &state) }
            state.candidates?.rows = IdentifiedArray(uniqueElements: cached.items.map(CandidateRow.init))
            state.candidates?.phase = .ready
            return .none

        case .rerunTapped:
            guard let sheet = state.candidates, sheet.phase == .ready else { return .none }
            return find(sheet.meetingID, &state)

        case let .found(id, found):
            guard state.candidates?.meetingID == id else { return reload() }
            state.candidates?.rows = IdentifiedArray(uniqueElements: found.items.map(CandidateRow.init))
            state.candidates?.phase = .ready
            state.candidates?.note = nil
            // 会議の費用が増えたので一覧を読み直す
            return reload()

        case let .failed(id, failure):
            guard state.candidates?.meetingID == id else { return .none }
            state.candidates?.phase = .ready
            state.candidates?.note = MeetingMessages.candidatesFailure(failure)
            return .none

        case let .toggled(wrong, on):
            state.candidates?.rows[id: wrong]?.checked = on
            return .none

        case let .edited(wrong, text):
            state.candidates?.rows[id: wrong]?.draft = text
            return .none

        case let .scopeChanged(scope):
            state.candidates?.scope = scope
            return .none

        case let .ignoreTapped(wrong):
            guard state.candidates?.rows.remove(id: wrong) != nil else { return .none }
            return .run { [meeting] send in
                do {
                    try await meeting.ignoreGlossaryCandidate(wrong)
                } catch {
                    Self.candidatesLog.error("今後出さない語を書けません: \(String(describing: type(of: error)), privacy: .public)")
                    await send(.candidates(.ignoreFailed(wrong)))
                }
            }

        case .ignoreFailed:
            state.candidates?.note = .candidatesIgnoreFailed
            return .none

        case let .lineTapped(wrong):
            guard let id = state.candidates?.meetingID, let line = state.candidates?.rows[id: wrong]?.line else { return .none }
            return open(id, ref: ChatRef(meetingID: id, line: line), &state)

        case .importTapped:
            guard let sheet = state.candidates, sheet.phase == .ready, !sheet.picks.isEmpty else { return .none }
            let id = sheet.meetingID
            let picks = sheet.picks
            let scope = sheet.scope
            state.candidates?.phase = .importing
            state.candidates?.note = nil
            return .run { [meeting] send in
                do {
                    await send(.candidates(.imported(id, try await meeting.importGlossaryCandidates(id, picks, scope))))
                } catch {
                    Self.candidatesLog.error("誤りの候補を辞書に入れられません: \(String(describing: type(of: error)), privacy: .public)")
                    await send(.candidates(.importFailed(id)))
                }
            }

        case let .imported(id, result):
            if let sheet = state.candidates, sheet.meetingID == id {
                let picks = sheet.picks
                let undo = result.previous.map { MeetingToast.Undo.glossaryImport(meetingID: id, picks: picks, scope: sheet.scope, previous: $0) }
                Self.showToast(.glossaryImported(picks.count), at: sheet.origin == .room ? .room(id) : .list, undo: undo, &state)
                state.candidates = nil
            }
            return .concatenate(.send(.glossary(.loaded(result.glossary))), .send(.detailLoaded(result.detail)))

        case let .importFailed(id):
            guard state.candidates?.meetingID == id else { return .none }
            state.candidates?.phase = .ready
            state.candidates?.note = .candidatesImportFailed
            return .none

        case .cancelled:
            // 探している途中でも止めない（止めると上限額を払うことになる。済めば結果は会議のフォルダに残る）
            state.candidates = nil
            return .none
        }
    }

    private func find(_ id: String, _ state: inout State) -> Effect<Action> {
        state.candidates?.phase = .searching
        state.candidates?.note = nil
        return .run { [meeting] send in
            do {
                await send(.candidates(.found(id, try await meeting.findGlossaryCandidates(id))))
            } catch let failure as ChatFailure {
                await send(.candidates(.failed(id, failure)))
            } catch {
                Self.candidatesLog.error("誤りの候補を探せません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.candidates(.failed(id, nil)))
            }
        }
    }
}
