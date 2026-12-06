import AppLogging
import Foundation
import MeetingDomain
import TranscriptDomain
import Translation

public struct MeetingTranslator: Sendable {
    public var readiness: @Sendable (_ source: MeetingLanguage) async -> TranslationReadiness
    public var translate: @Sendable (_ texts: [String], _ source: MeetingLanguage) async throws(TranslationFailure) -> [String]

    public init(
        readiness: @escaping @Sendable (_ source: MeetingLanguage) async -> TranslationReadiness,
        translate: @escaping @Sendable (_ texts: [String], _ source: MeetingLanguage) async throws(TranslationFailure) -> [String]
    ) {
        self.readiness = readiness
        self.translate = translate
    }

    public static let unavailable = Self(
        readiness: { _ in .unsupported },
        translate: { _, _ throws(TranslationFailure) in throw .notInstalled }
    )

    public static func live() -> Self {
        let sessions = TranslationSessions { LiveTranslationSession($0) }
        return Self(
            readiness: { source in
                TranslationReadiness(await LiveTranslationSession.availability().status(from: source.localeLanguage, to: source.translationTarget.localeLanguage))
            },
            translate: { texts, source throws(TranslationFailure) in try await sessions.translate(texts, from: source) }
        )
    }
}

extension MeetingLanguage {
    var localeLanguage: Locale.Language { Locale.Language(identifier: code) }
}

extension TranslationReadiness {
    init(_ status: LanguageAvailability.Status) {
        switch status {
        case .installed: self = .installed
        case .supported: self = .needsDownload
        case .unsupported: self = .unsupported
        @unknown default: self = .unsupported
        }
    }
}

protocol TranslatingSession: AnyObject, Sendable {
    func translate(_ texts: [String]) async throws -> [String]
}

actor TranslationSessions {
    private static let log = AppLog.logger("MeetingTranslator")

    private let make: @Sendable (MeetingLanguage) -> any TranslatingSession
    private var sessions: [MeetingLanguage: any TranslatingSession] = [:]
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(make: @escaping @Sendable (MeetingLanguage) -> any TranslatingSession) {
        self.make = make
    }

    func translate(_ texts: [String], from source: MeetingLanguage) async throws(TranslationFailure) -> [String] {
        guard !texts.isEmpty else { return [] }
        await takeTurn()
        defer { passTurn() }
        guard !Task.isCancelled else { throw .cancelled }
        do {
            return try await attempt(texts, from: source)
        } catch let failure as TranslationFailure {
            throw failure
        } catch {
            guard !Task.isCancelled else { throw .cancelled }
            Self.log.notice("訳のセッションを作り直してやり直します: \(String(describing: type(of: error)), privacy: .public)")
        }
        do {
            return try await attempt(texts, from: source)
        } catch let failure as TranslationFailure {
            throw failure
        } catch {
            guard !Task.isCancelled else { throw .cancelled }
            Self.log.error("作り直しても訳せません: \(String(describing: type(of: error)), privacy: .public)")
            throw .failed
        }
    }

    private func attempt(_ texts: [String], from source: MeetingLanguage) async throws -> [String] {
        let session = sessions[source] ?? make(source)
        sessions[source] = session
        do {
            return try await session.translate(texts)
        } catch {
            sessions[source] = nil
            if TranslationError.notInstalled ~= error { throw TranslationFailure.notInstalled }
            throw error
        }
    }

    private func takeTurn() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func passTurn() {
        guard !waiting.isEmpty else {
            busy = false
            return
        }
        waiting.removeFirst().resume()
    }
}

final class LiveTranslationSession: TranslatingSession {
    private static let log = AppLog.logger("MeetingTranslator")

    private nonisolated(unsafe) let session: TranslationSession

    init(_ source: MeetingLanguage) {
        if #available(macOS 26.4, *) {
            session = TranslationSession(installedSource: source.localeLanguage, target: source.translationTarget.localeLanguage, preferredStrategy: .lowLatency)
        } else {
            session = TranslationSession(installedSource: source.localeLanguage, target: source.translationTarget.localeLanguage)
        }
    }

    static func availability() -> LanguageAvailability {
        if #available(macOS 26.4, *) { return LanguageAvailability(preferredStrategy: .lowLatency) }
        return LanguageAvailability()
    }

    func translate(_ texts: [String]) async throws -> [String] {
        let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
        let responses = try await session.translations(from: requests)
        var byIndex: [Int: String] = [:]
        for response in responses {
            guard let index = response.clientIdentifier.flatMap(Int.init) else { continue }
            byIndex[index] = response.targetText
        }
        let ordered = texts.indices.compactMap { byIndex[$0] }
        guard ordered.count == texts.count else {
            Self.log.error("訳の数が合いません（\(ordered.count, privacy: .public) / \(texts.count, privacy: .public)）")
            throw TranslationFailure.failed
        }
        return ordered
    }
}
