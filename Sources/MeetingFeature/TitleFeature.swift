import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

extension MeetingFeature {
    static let titleLog = AppLog.logger("MeetingFeature")

    @CasePathable
    public enum TitleAction: Sendable {
        case setupChanged(String)
        case submitted(meetingID: String, String)
        case saved(MeetingMeta)
        case failed
    }

    func title(_ action: TitleAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .setupChanged(text):
            state.titleText = text
            return .none

        case let .submitted(id, text):
            let title = MeetingTitle.normalize(text)
            guard let current = state.meetings.first(where: { $0.id == id })?.meta ?? state.recordingMeta, current.id == id,
                  current.title != title else { return .none }
            return saveTitle(id, title)

        case let .saved(meta):
            if let index = state.meetings.firstIndex(where: { $0.id == meta.id }) { state.meetings[index].meta.title = meta.title }
            if case var .recording(recording) = state.phase, recording.id == meta.id {
                recording.title = meta.title
                state.phase = .recording(recording)
            }
            return .none

        case .failed:
            state.banner = .titleSaveFailed
            return .none
        }
    }

    func titleOnStart(_ meta: MeetingMeta, _ state: inout State) -> Effect<Action> {
        guard let title = MeetingTitle.normalize(state.titleText) else { return .none }
        state.titleText = ""
        return saveTitle(meta.id, title)
    }

    private func saveTitle(_ id: String, _ title: String?) -> Effect<Action> {
        .run { [meeting] send in
            do {
                await send(.title(.saved(try await meeting.setTitle(id, title))))
            } catch {
                Self.titleLog.error("会議名を書けません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.title(.failed))
            }
        }
    }
}

extension MeetingFeature.State {
    public var recordingMeta: MeetingMeta? {
        if case let .recording(meta) = phase { return meta }
        return nil
    }
}
