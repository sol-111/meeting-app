import AppLogging
import ComposableArchitecture
import Foundation
import MeetingDomain
import TranscriptDomain

public struct LineDraft: Equatable, Sendable {
    public var lineID: UUID
    public var text: String

    public init(lineID: UUID, text: String) {
        self.lineID = lineID
        self.text = text
    }
}

public struct MergeDraft: Equatable, Sendable {
    public var from: SpeakerLabel?
    public var into: SpeakerLabel?

    public init(from: SpeakerLabel? = nil, into: SpeakerLabel? = nil) {
        self.from = from
        self.into = into
    }

    public var change: TranscriptChange? {
        guard let from, let into, from != into, from.channel == into.channel else { return nil }
        return .merge(from: from, into: into)
    }
}

public enum TranscriptEditDisplay {
    public static func speakers(_ lines: [NumberedLine], channel: Channel? = nil) -> [SpeakerLabel] {
        var seen: [SpeakerLabel] = []
        for line in lines where channel.map({ line.utterance.channel == $0 }) ?? line.utterance.channel.isNumbered {
            if !seen.contains(line.utterance.speaker) { seen.append(line.utterance.speaker) }
        }
        return seen.sorted { ($0.channel.rawValue, $0.number ?? 0) < ($1.channel.rawValue, $1.number ?? 0) }
    }

    public static func refusal(_ refusal: TranscriptEditRefusal?) -> MeetingText {
        switch refusal {
        case .busy: .transcriptEditBusy
        case .notFound: .transcriptEditNotFound
        case .unreadable: .transcriptEditUnreadable
        case .rejected(.emptyText): .transcriptEditEmpty
        case .rejected(.tooLong): .transcriptEditTooLong
        case .rejected(.otherChannel), .rejected(.sameSpeaker): .transcriptEditSpeaker
        case .write, nil: .transcriptEditFailed
        }
    }
}

extension MeetingFeature {
    @CasePathable
    public enum TranscriptEditAction: Sendable {
        case lineEditTapped(UUID)
        case lineTextChanged(String)
        case lineEditCancelled
        case lineEditSaveTapped
        case speakerChosen(UUID, SpeakerLabel)
        case lineReverted(UUID)
        case mergeTapped
        case mergeFromChanged(SpeakerLabel?)
        case mergeIntoChanged(SpeakerLabel?)
        case mergeCancelled
        case mergeConfirmed
        case saved(MeetingDetailData)
        case failed(TranscriptEditRefusal?)
    }

    func transcriptEdit(_ id: String, _ action: TranscriptEditAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .lineEditTapped(lineID):
            guard let line = state.rooms[id: id]?.data?.lines.first(where: { $0.utterance.id == lineID }) else { return .none }
            state.rooms[id: id]?.lineDraft = LineDraft(lineID: lineID, text: line.utterance.text)
            return .none
        case let .lineTextChanged(text):
            state.rooms[id: id]?.lineDraft?.text = text
            return .none
        case .lineEditCancelled:
            state.rooms[id: id]?.lineDraft = nil
            return .none
        case .lineEditSaveTapped:
            guard let draft = state.rooms[id: id]?.lineDraft else { return .none }
            return send(id, .text(draft.lineID, draft.text))
        case let .speakerChosen(lineID, speaker):
            return send(id, .speaker(lineID, speaker))
        case let .lineReverted(lineID):
            return send(id, .revert(lineID))
        case .mergeTapped:
            state.rooms[id: id]?.merge = MergeDraft()
            return .none
        case let .mergeFromChanged(label):
            state.rooms[id: id]?.merge?.from = label
            if let label, state.rooms[id: id]?.merge?.into?.channel != label.channel { state.rooms[id: id]?.merge?.into = nil }
            return .none
        case let .mergeIntoChanged(label):
            state.rooms[id: id]?.merge?.into = label
            return .none
        case .mergeCancelled:
            state.rooms[id: id]?.merge = nil
            return .none
        case .mergeConfirmed:
            guard let change = state.rooms[id: id]?.merge?.change else { return .none }
            return send(id, change)
        case let .saved(data):
            state.rooms[id: id]?.data = data
            state.rooms[id: id]?.lineDraft = nil
            state.rooms[id: id]?.merge = nil
            return .none
        case let .failed(refusal):
            state.banner = TranscriptEditDisplay.refusal(refusal)
            return .none
        }
    }

    private func send(_ id: String, _ change: TranscriptChange) -> Effect<Action> {
        .run { [meeting] send in
            do {
                await send(.room(id, .transcript(.saved(try await meeting.editTranscript(id, change)))))
            } catch let refusal as TranscriptEditRefusal {
                await send(.room(id, .transcript(.failed(refusal))))
            } catch {
                Self.transcriptLog.error("文字起こしを直せません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.room(id, .transcript(.failed(nil))))
            }
        }
    }

    static let transcriptLog = AppLog.logger("TranscriptEdit")
}
