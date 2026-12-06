import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

/// 設定の窓の「自分の声」（docs/decisions/2026-12-04_meeting-voiceprints.md「実装（自分だけ）」）
@Reducer
public struct VoiceFeature: Sendable {
    private static let log = AppLog.logger("VoiceFeature")

    public enum Notice: Equatable, Sendable {
        case learned
        case cleared
        case failed(VoiceEnrollFailure)
        case writeFailed
    }

    @ObservableState
    public struct State: Equatable {
        public var status = VoiceStatus()
        public var enrolling = false
        public var progress = 0.0
        public var notice: Notice?
        public var confirmingClear = false

        public init(status: VoiceStatus = VoiceStatus(), enrolling: Bool = false, progress: Double = 0, notice: Notice? = nil, confirmingClear: Bool = false) {
            self.status = status
            self.enrolling = enrolling
            self.progress = progress
            self.notice = notice
            self.confirmingClear = confirmingClear
        }
    }

    public enum Action: Sendable, Equatable {
        case task
        case statusLoaded(VoiceStatus)
        case enabledChanged(Bool)
        case saved(VoiceStatus?)
        case enrollTapped
        case enroll(VoiceEnrollEvent)
        case clearTapped
        case clearCancelled
        case clearConfirmed
        case cleared(VoiceStatus?)
    }

    @Dependency(\.meeting) var meeting

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return .run { [meeting] send in await send(.statusLoaded(meeting.voiceStatus())) }

            case let .statusLoaded(status):
                state.status = status
                return .none

            case let .enabledChanged(on):
                state.status.enabled = on
                return .run { [meeting] send in
                    do {
                        await send(.saved(try await meeting.setVoiceMatching(on)))
                    } catch {
                        Self.log.error("見分ける設定を書けません")
                        await send(.saved(nil))
                    }
                }

            case let .saved(status):
                if let status { state.status = status } else { state.notice = .writeFailed }
                return .none

            case .enrollTapped:
                guard !state.enrolling else { return .none }
                state.enrolling = true
                state.progress = 0
                state.notice = nil
                return .run { [meeting] send in
                    for await event in await meeting.enrollVoice() { await send(.enroll(event)) }
                }

            case let .enroll(.progress(value)):
                state.progress = value
                return .none

            case let .enroll(.finished(result)):
                state.enrolling = false
                state.progress = 0
                switch result {
                case let .success(status):
                    state.status = status
                    state.notice = .learned
                case let .failure(failure):
                    state.notice = .failed(failure)
                }
                return .none

            case .clearTapped:
                state.confirmingClear = true
                return .none

            case .clearCancelled:
                state.confirmingClear = false
                return .none

            case .clearConfirmed:
                state.confirmingClear = false
                return .run { [meeting] send in
                    do {
                        await send(.cleared(try await meeting.clearVoice()))
                    } catch {
                        Self.log.error("覚えた声を消せません")
                        await send(.cleared(nil))
                    }
                }

            case let .cleared(status):
                if let status {
                    state.status = status
                    state.notice = .cleared
                } else {
                    state.notice = .writeFailed
                }
                return .none
            }
        }
    }
}
