import AppLogging
import ClaudeCLIKit
import Foundation
import MeetingDomain
import TranscriptDomain
import TranscriptEngine

/// ② に使うモデルが置かれているかを見る・置く口（テストでは差し替える）
public struct ModelProvisioning: Sendable {
    public var ready: @Sendable () -> Bool
    public var install: @Sendable (_ progress: @escaping @Sendable (ModelInstallProgress) -> Void) async throws(ModelInstallFailure) -> Void

    public init(
        ready: @escaping @Sendable () -> Bool,
        install: @escaping @Sendable (_ progress: @escaping @Sendable (ModelInstallProgress) -> Void) async throws(ModelInstallFailure) -> Void
    ) {
        self.ready = ready
        self.install = install
    }

    /// `ModelStore` で固定どおりに落として照合して置く（Hugging Face の許した宛先だけ。`ModelDownloadHost`）
    public static func live(store: ModelStore, models: [MeetingModel] = LiveFinalizeSteps.models) -> Self {
        Self(
            ready: { models.allSatisfy { store.status(of: $0) == .installed } },
            install: { progress throws(ModelInstallFailure) in
                let missing = models.filter { store.status(of: $0) != .installed }
                for (index, model) in missing.enumerated() {
                    do {
                        try await store.install(model) { done, total in
                            progress(.downloading(model: index + 1, models: missing.count, done: done, total: total))
                        }
                    } catch {
                        throw failure(error)
                    }
                }
            }
        )
    }

    /// 置けなかった理由に分ける
    static func failure(_ error: any Error) -> ModelInstallFailure {
        switch error {
        case let store as ModelStore.Failure:
            switch store {
            case .hashMismatch: .hashMismatch
            case .disallowedHost: .disallowedHost
            case .httpStatus: .network
            case .busy: .busy
            case .unsafePath, .invalidURL: .other
            }
        case is URLError: .network
        default: .other
        }
    }
}

extension MeetingCoordinator.Environment {
    private static let log = AppLog.logger("MeetingEnvironment")

    /// 本物の環境。置き場は呼ぶ側が渡す（会議のアプリ BakupuMeeting が `MeetingPaths.live` を渡す）
    public static func live(paths: MeetingPaths, home: String = NSHomeDirectory()) -> Self {
        Self(
            store: MeetingStore(root: paths.meetings),
            makeSource: { track, choice in
                switch track {
                case .mic: MicrophoneSource(choice: choice)
                // S4 が済むまでは全体から自分（会議のアプリ）と HQ を除いて取る（docs/decisions/2026-11-11_meeting-advisor.md「実装で決めたこと」）
                case .remote: RemoteTapSource(target: .allExceptSelf)
                }
            },
            recognize: LiveRecognizer.speechTranscriber,
            resolveClaude: {
                do {
                    let resolved = try ClaudeLocator.resolve(home: home, logger: AppLog.logger("ClaudeLocator"))
                    return (resolved.claudePath, resolved.environment)
                } catch {
                    log.error("claude が見つかりません")
                    return nil
                }
            },
            homeDirectory: home,
            advisorProcess: AdvisorRunner.liveProcess,
            finalizeSteps: LiveFinalizeSteps(modelRoot: paths.models),
            models: .live(store: ModelStore(root: paths.models)),
            translator: .live()
        )
    }
}
