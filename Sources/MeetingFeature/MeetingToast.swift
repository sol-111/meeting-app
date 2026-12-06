import ComposableArchitecture
import Foundation
import MeetingDomain

/// 窓の下に出す短い知らせ（できたこと＋元に戻す）
public struct MeetingToast: Equatable, Sendable, Identifiable {
    public enum Place: Equatable, Sendable {
        /// 一覧の窓
        case list
        /// その会議の窓
        case room(String)
    }

    public enum Message: Equatable, Sendable {
        case copiedTranscript
        case copiedLine(Int)
        case copiedAnswer
        /// 誤りの候補を辞書に入れて当て直した（語の数）
        case glossaryImported(Int)
        case glossaryImportReverted
        /// 会議をゴミ箱へ移した（会議名）
        case trashed(String)
        /// 会議を完全に消した（会議名）
        case deletedPermanently(String)
        /// 声で自動に付けた「自分」を外した
        case notSelf
    }

    public enum Undo: Equatable, Sendable {
        /// 誤りの候補の取り込みを元に戻す
        case glossaryImport(meetingID: String, picks: [GlossaryPick], scope: GlossaryScope, previous: Glossary)
    }

    public var id: Int
    public var message: Message
    public var place: Place
    public var undo: Undo?

    public init(id: Int, message: Message, place: Place, undo: Undo? = nil) {
        self.id = id
        self.message = message
        self.place = place
        self.undo = undo
    }
}

extension MeetingFeature {
    @CasePathable
    public enum ToastAction: Sendable {
        case shown(MeetingToast.Message, MeetingToast.Place)
        case dismissed(Int)
        case undoTapped(Int)
        case importReverted(String, GlossaryImport)
        case undoFailed
    }

    /// 知らせを出す（前の知らせは置き換える）
    static func showToast(_ message: MeetingToast.Message, at place: MeetingToast.Place, undo: MeetingToast.Undo? = nil, _ state: inout State) {
        state.toastSerial += 1
        state.toast = MeetingToast(id: state.toastSerial, message: message, place: place, undo: undo)
    }

    func toast(_ action: ToastAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .shown(message, place):
            Self.showToast(message, at: place, &state)
            return .none

        case let .dismissed(id):
            if state.toast?.id == id { state.toast = nil }
            return .none

        case let .undoTapped(id):
            guard let toast = state.toast, toast.id == id, let undo = toast.undo else { return .none }
            state.toast = nil
            switch undo {
            case let .glossaryImport(meetingID, picks, scope, previous):
                return .run { [meeting] send in
                    do {
                        await send(.toast(.importReverted(meetingID, try await meeting.revertGlossaryImport(meetingID, picks, scope, previous))))
                    } catch {
                        await send(.toast(.undoFailed))
                    }
                }
            }

        case let .importReverted(id, result):
            Self.showToast(.glossaryImportReverted, at: .room(id), &state)
            return .concatenate(.send(.glossary(.loaded(result.glossary))), .send(.detailLoaded(result.detail)))

        case .undoFailed:
            state.banner = .undoFailed
            return .none
        }
    }
}

extension MeetingMessages {
    static func toast(_ message: MeetingToast.Message) -> String {
        switch message {
        case .copiedTranscript: MeetingText.toastCopiedTranscript.text
        case let .copiedLine(number): String(format: MeetingText.toastCopiedLine.text, number)
        case .copiedAnswer: MeetingText.toastCopiedAnswer.text
        case let .glossaryImported(count): String(format: MeetingText.toastGlossaryImported.text, count)
        case .glossaryImportReverted: MeetingText.toastGlossaryImportReverted.text
        case let .trashed(title): String(format: MeetingText.toastTrashed.text, title)
        case let .deletedPermanently(title): String(format: MeetingText.toastDeletedPermanently.text, title)
        case .notSelf: MeetingText.toastNotSelf.text
        }
    }
}
