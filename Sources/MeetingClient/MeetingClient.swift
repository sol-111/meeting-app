import Dependencies
import DependenciesMacros
import Foundation
import MeetingDomain
import TranscriptDomain

@DependencyClient
public struct MeetingClient: Sendable {
    public var start: @Sendable (_ setup: MeetingSetup) async throws -> AsyncStream<MeetingEvent>
    public var stop: @Sendable () async -> Void
    public var continueRecording: @Sendable () async -> Void
    public var isRecording: @Sendable () -> Bool = { false }
    public var closeForTermination: @Sendable () -> String? = { nil }
    public var soundCheck: @Sendable (_ setup: MeetingSetup) async -> SoundCheck.Report? = { _ in nil }
    public var meetings: @Sendable () async -> [MeetingSummary] = { [] }
    public var transcript: @Sendable (_ id: String) async -> [Utterance] = { _ in [] }
    public var delete: @Sendable (_ id: String) async throws -> Void
    public var deletePermanently: @Sendable (_ id: String) async throws -> Void
    public var finalizeUpdates: @Sendable () async -> AsyncStream<FinalizeProgress> = { AsyncStream { $0.finish() } }
    public var refinalize: @Sendable (_ id: String) async -> Void
    public var discardAudio: @Sendable (_ id: String) async throws -> Void
    public var unfinished: @Sendable () async -> [MeetingSummary] = { [] }
    public var audioRetention: @Sendable () async -> AudioRetentionReport = { AudioRetentionReport() }
    public var modelsReady: @Sendable () async -> Bool = { true }
    public var installModels: @Sendable () async -> AsyncStream<ModelInstallProgress> = { AsyncStream { $0.finish() } }
    public var customTags: @Sendable () async -> [String] = { [] }
    public var preferences: @Sendable () async -> MeetingPreferences = { MeetingPreferences() }
    public var saveDetection: @Sendable (_ settings: MeetingDetectionSettings) async throws -> Void
    public var saveHotkeys: @Sendable (_ settings: HotkeySettings) async throws -> Void
    public var saveFloatingWhileRecording: @Sendable (_ on: Bool) async throws -> Void
    public var meetingApps: @Sendable () async -> AsyncStream<Set<MeetingApp>> = { AsyncStream { $0.finish() } }
    public var addTag: @Sendable (_ name: String) async throws -> [String]
    public var setSpeakerNames: @Sendable (_ id: String, _ names: SpeakerNames) async throws -> Void
    public var detail: @Sendable (_ id: String) async -> MeetingDetailData = { MeetingDetailData(meetingID: $0, lines: [], naming: .final) }
    public var editTranscript: @Sendable (_ id: String, _ change: TranscriptChange) async throws -> MeetingDetailData
    public var glossary: @Sendable () async throws -> Glossary
    public var upsertGlossaryEntry: @Sendable (_ entry: GlossaryEntry, _ scope: GlossaryScope, _ previous: String?) async throws -> Glossary
    public var removeGlossaryEntry: @Sendable (_ term: String, _ scope: GlossaryScope) async throws -> Glossary
    /// 語を別の欄へ移す（設定の窓の「効く範囲」）
    public var moveGlossaryEntry: @Sendable (_ term: String, _ from: GlossaryScope, _ to: GlossaryScope) async throws -> Glossary
    /// 前の辞書に戻す（設定の窓の「元に戻す」）
    public var restoreGlossary: @Sendable (_ previous: Glossary) async throws -> Glossary
    /// 最後に探した誤りの候補（Claude は呼ばない）
    public var glossaryCandidates: @Sendable (_ id: String) async -> GlossaryCandidateSet? = { _ in nil }
    /// 誤りの候補を Claude（Haiku）で探す（押したときだけ）
    public var findGlossaryCandidates: @Sendable (_ id: String) async throws -> GlossaryCandidateSet
    public var importGlossaryCandidates: @Sendable (_ id: String, _ picks: [GlossaryPick], _ scope: GlossaryScope) async throws -> GlossaryImport
    /// 誤りの候補の取り込みを元に戻し、その会議に当て直す
    public var revertGlossaryImport: @Sendable (_ id: String, _ picks: [GlossaryPick], _ scope: GlossaryScope, _ previous: Glossary) async throws -> GlossaryImport
    public var ignoreGlossaryCandidate: @Sendable (_ wrong: String) async throws -> Void
    public var setTitle: @Sendable (_ id: String, _ title: String?) async throws -> MeetingMeta
    public var search: @Sendable (_ query: MeetingSearchQuery) async -> [MeetingSearchHit] = { _ in [] }
    public var chatHistory: @Sendable (_ id: String) async -> [ChatTurn] = { _ in [] }
    public var ask: @Sendable (_ id: String, _ question: String) async throws -> ChatTurn
    public var clearChat: @Sendable (_ id: String) async throws -> Void
    public var translationReadiness: @Sendable (_ language: MeetingLanguage) async -> TranslationReadiness = { _ in .unsupported }
    public var translateDetail: @Sendable (_ id: String) async throws -> [UUID: String]
    /// 覚えた自分の声のようす（数だけ）
    public var voiceStatus: @Sendable () async -> VoiceStatus = { VoiceStatus() }
    public var setVoiceMatching: @Sendable (_ on: Bool) async throws -> VoiceStatus
    public var clearVoice: @Sendable () async throws -> VoiceStatus
    /// 選んでいるマイクで録って自分の声を覚える（進みと結果を流す）
    public var enrollVoice: @Sendable () async -> AsyncStream<VoiceEnrollEvent> = { AsyncStream { $0.finish() } }
    /// 設定の自分の名前を変え、できている transcript.txt を書き直す（書き直した会議の数を返す）
    public var saveSelfName: @Sendable (_ name: String?) async throws -> Int
    /// 自分のアイコン（256×256 の JPEG）。無ければ nil
    public var avatar: @Sendable () async -> Data? = { nil }
    public var saveAvatar: @Sendable (_ jpeg: Data) async throws -> Void
    public var removeAvatar: @Sendable () async throws -> Void
    public var shutdown: @Sendable () async -> Void
}

extension MeetingClient: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var meeting: MeetingClient {
        get { self[MeetingClient.self] }
        set { self[MeetingClient.self] = newValue }
    }
}
