import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
import TranscriptDomain

/// 設定の窓の「自分」（自分の名前とアイコン。全部の会議で共通）
@Reducer
public struct ProfileFeature: Sendable {
    private static let log = AppLog.logger("ProfileFeature")

    public enum Notice: Equatable, Sendable {
        /// 名前を保存し、transcript.txt を書き直した（数）
        case nameSaved(rewritten: Int)
        case avatarSaved
        case avatarRemoved
        case avatarFailed(AvatarImage.Failure)
        case writeFailed
    }

    @ObservableState
    public struct State: Equatable {
        public var loaded = false
        /// 入力中の名前
        public var name = ""
        /// 保存してある名前（空なら nil）
        public var savedName: String?
        /// 256×256 の JPEG。無ければ初めのアイコン
        public var avatar: Data?
        /// アイコンを替えるたびに増やす（画面の画像のキャッシュの鍵）
        public var revision = 0
        public var saving = false
        public var notice: Notice?

        public init(name: String = "", savedName: String? = nil, avatar: Data? = nil, revision: Int = 0, loaded: Bool = false) {
            self.name = name
            self.savedName = savedName
            self.avatar = avatar
            self.revision = revision
            self.loaded = loaded
        }

        /// 出す名前（空なら「自分」）
        public var displayName: String { SpeakerNames(selfName: savedName).selfDisplayName }

        /// 入力中の名前が保存してあるものと違う
        public var nameChanged: Bool { savedName != SpeakerNames.normalize(name) }
    }

    public enum Action: Sendable, Equatable {
        case task
        case loaded(name: String?, avatar: Data?)
        case nameEdited(String)
        case nameCommitted
        case nameSaved(name: String?, rewritten: Int)
        case avatarRendered(Data)
        case avatarFailed(AvatarImage.Failure)
        case avatarRemoveTapped
        case avatarSaved(Data?)
        case writeFailed
        case noticeDismissed
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Sendable, Equatable {
            /// 名前が変わった（会議の一覧と開いている会議の窓を読み直す）
            case nameChanged
        }
    }

    @Dependency(\.meeting) var meeting
    @Dependency(\.continuousClock) var clock

    /// できたことの知らせは少しで消す（失敗の知らせは、次の操作か設定を閉じるまで残す）
    public static let noticeDuration: Duration = .seconds(4)
    private enum CancelID { case notice }

    private func dismissNoticeLater() -> Effect<Action> {
        .run { [clock] send in
            try await clock.sleep(for: Self.noticeDuration)
            await send(.noticeDismissed)
        }
        .cancellable(id: CancelID.notice, cancelInFlight: true)
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                guard !state.loaded else { return .none }
                state.loaded = true
                return .run { [meeting] send in
                    let name = await meeting.preferences().selfName
                    await send(.loaded(name: name, avatar: await meeting.avatar()))
                }

            case let .loaded(name, avatar):
                state.savedName = name
                state.name = name ?? ""
                if state.avatar != avatar {
                    state.avatar = avatar
                    state.revision += 1
                }
                return .none

            case let .nameEdited(text):
                state.name = text
                return .none

            case .nameCommitted:
                let next = SpeakerNames.normalize(state.name)
                if next == nil, !state.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // 長すぎる・制御文字を含む名前は保存しない（前の名前に戻す）
                    state.name = state.savedName ?? ""
                    return .none
                }
                guard next != state.savedName, !state.saving else { return .none }
                state.saving = true
                return .run { [meeting] send in
                    do {
                        let rewritten = try await meeting.saveSelfName(next)
                        await send(.nameSaved(name: next, rewritten: rewritten))
                    } catch {
                        Self.log.error("自分の名前を書けません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.writeFailed)
                    }
                }

            case let .nameSaved(name, rewritten):
                state.saving = false
                state.savedName = name
                state.name = name ?? ""
                state.notice = .nameSaved(rewritten: rewritten)
                return .merge(.send(.delegate(.nameChanged)), dismissNoticeLater())

            case let .avatarRendered(jpeg):
                return .run { [meeting] send in
                    do {
                        try await meeting.saveAvatar(jpeg)
                        await send(.avatarSaved(jpeg))
                    } catch {
                        Self.log.error("自分のアイコンを書けません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.writeFailed)
                    }
                }

            case let .avatarFailed(failure):
                state.notice = .avatarFailed(failure)
                return .cancel(id: CancelID.notice)

            case .avatarRemoveTapped:
                guard state.avatar != nil else { return .none }
                return .run { [meeting] send in
                    do {
                        try await meeting.removeAvatar()
                        await send(.avatarSaved(nil))
                    } catch {
                        Self.log.error("自分のアイコンを消せません: \(String(describing: type(of: error)), privacy: .public)")
                        await send(.writeFailed)
                    }
                }

            case let .avatarSaved(jpeg):
                state.avatar = jpeg
                state.revision += 1
                state.notice = jpeg == nil ? .avatarRemoved : .avatarSaved
                return dismissNoticeLater()

            case .writeFailed:
                state.saving = false
                state.name = state.savedName ?? ""
                state.notice = .writeFailed
                return .cancel(id: CancelID.notice)

            case .noticeDismissed:
                state.notice = nil
                return .cancel(id: CancelID.notice)

            case .delegate:
                return .none
            }
        }
    }
}
