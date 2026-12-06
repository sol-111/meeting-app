import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
import TranscriptDomain

extension MeetingFeature {
    static let translationLog = AppLog.logger("MeetingFeature")

    public struct TranslationState: Equatable, Sendable {
        public var language: MeetingLanguage = .japanese
        public var enabled = false
        public var readiness: TranslationReadiness?
        public var installing: TranslationInstall?
        public var lines: [UUID: String] = [:]

        public init() {}
    }

    public enum InstallHost: Hashable, Sendable {
        case list
        case room(String)
    }

    public struct TranslationInstall: Equatable, Sendable {
        public var language: MeetingLanguage
        public var host: InstallHost

        public init(language: MeetingLanguage, host: InstallHost) {
            self.language = language
            self.host = host
        }
    }

    public struct DetailTranslation: Equatable, Sendable {
        public var running = false
        public var unavailable: TranslationReadiness?

        public init(running: Bool = false, unavailable: TranslationReadiness? = nil) {
            self.running = running
            self.unavailable = unavailable
        }
    }

    @CasePathable
    public enum TranslationAction: Sendable {
        case languageChanged(MeetingLanguage)
        case toggled(Bool)
        case checked(MeetingLanguage, TranslationReadiness)
        case installTapped(MeetingLanguage, InstallHost)
        case installFinished(InstallHost, Bool)
        case installHostClosed(InstallHost)
        case windowActivated
        case detailToggled(String, Bool)
        case detailTranslated(id: String, [UUID: String])
        case detailFailed(id: String, TranslationFailure?)
    }

    func translation(_ action: TranslationAction, _ state: inout State) -> Effect<Action> {
        switch action {
        case let .languageChanged(language):
            guard state.isIdle else { return .none }
            state.translation.language = language
            state.translation.readiness = nil
            return checkTranslation(state)

        case let .toggled(on):
            guard state.isIdle else { return .none }
            state.translation.enabled = on
            return checkTranslation(state)

        case let .checked(language, readiness):
            guard language == state.translation.language else { return .none }
            state.translation.readiness = readiness
            return .none

        case let .installTapped(language, host):
            guard state.translation.installing == nil else { return .none }
            state.translation.installing = TranslationInstall(language: language, host: host)
            return .none

        case let .installFinished(host, installed):
            guard state.translation.installing?.host == host else { return .none }
            state.translation.installing = nil
            if !installed { state.banner = .translationInstallFailed }
            return recheckTranslation(&state)

        case let .installHostClosed(host):
            guard state.translation.installing?.host == host else { return .none }
            state.translation.installing = nil
            return recheckTranslation(&state)

        case .windowActivated:
            guard state.translation.installing == nil else { return .none }
            return recheckTranslation(&state)

        case let .detailToggled(id, on):
            guard state.rooms[id: id]?.data != nil else { return .none }
            state.rooms[id: id]?.showsTranslation = on
            return translateRoomIfShown(id, &state)

        case let .detailTranslated(id, translations):
            guard state.rooms[id: id]?.data != nil else { return .none }
            state.rooms[id: id]?.data?.translations = translations
            state.rooms[id: id]?.translation = DetailTranslation()
            return .none

        case let .detailFailed(id, failure):
            guard state.rooms[id: id] != nil else { return .none }
            state.rooms[id: id]?.translation.running = false
            switch failure {
            case .notInstalled: state.rooms[id: id]?.translation.unavailable = .needsDownload
            case .unsupported: state.rooms[id: id]?.translation.unavailable = .unsupported
            case .cancelled: break
            case .failed, .notFound, .write, nil: state.banner = .translationDetailFailed
            }
            return .none
        }
    }

    private func recheckTranslation(_ state: inout State) -> Effect<Action> {
        let waiting = state.rooms.filter { $0.translation.unavailable == .needsDownload }.map(\.id)
        let rooms = waiting.map { translateRoomIfShown($0, &state) }
        return .merge([state.isIdle ? checkTranslation(state) : .none] + rooms)
    }

    func checkTranslation(_ state: State) -> Effect<Action> {
        guard state.translation.enabled else { return .none }
        let language = state.translation.language
        return .run { [meeting] send in
            await send(.translation(.checked(language, await meeting.translationReadiness(language))))
        }
    }

    func translateRoomIfShown(_ id: String, _ state: inout State) -> Effect<Action> {
        guard let room = state.rooms[id: id], room.data != nil, room.showsTranslation else { return .none }
        state.rooms[id: id]?.translation = DetailTranslation(running: true)
        return .run { [meeting] send in
            do {
                await send(.translation(.detailTranslated(id: id, try await meeting.translateDetail(id))))
            } catch let failure as TranslationFailure {
                if ![.notInstalled, .unsupported, .cancelled].contains(failure) { Self.translationLog.error("会議の文字起こしを訳せません: \(String(describing: failure), privacy: .public)") }
                await send(.translation(.detailFailed(id: id, failure)))
            } catch {
                Self.translationLog.error("会議の文字起こしを訳せません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.translation(.detailFailed(id: id, nil)))
            }
        }
        .cancellable(id: CancelID.roomTranslation(id), cancelInFlight: true)
    }
}
