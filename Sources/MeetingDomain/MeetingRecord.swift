import Foundation
import TranscriptDomain

public struct MeetingSetup: Codable, Equatable, Sendable {
    public var scene: MeetingScene
    public var tags: [String]
    public var microphone: MicrophoneChoice
    public var language: MeetingLanguage
    public var translate: Bool
    public var app: MeetingApp?

    public init(
        scene: MeetingScene, tags: [String] = [], microphone: MicrophoneChoice = .auto,
        language: MeetingLanguage = .japanese, translate: Bool = false, app: MeetingApp? = nil
    ) {
        self.scene = scene
        self.tags = tags
        self.microphone = microphone
        self.language = language
        self.translate = translate
        self.app = app
    }

    /// 前の版の meeting.json にある助言・下書き・議事録の型のキーは読まずに捨てる
    enum CodingKeys: String, CodingKey {
        case scene, tags, microphone, language, translate, app
        case project
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scene = try c.decode(MeetingScene.self, forKey: .scene)
        if let tags = try c.decodeIfPresent([String].self, forKey: .tags) {
            self.tags = tags
        } else {
            tags = try c.decodeIfPresent(String.self, forKey: .project).map { [$0] } ?? []
        }
        microphone = (try? c.decodeIfPresent(String.self, forKey: .microphone)).flatMap(MicrophoneChoice.init(rawValue:)) ?? .auto
        language = (try? c.decodeIfPresent(String.self, forKey: .language)).flatMap(MeetingLanguage.init(rawValue:)) ?? .japanese
        translate = (try? c.decodeIfPresent(Bool.self, forKey: .translate)) ?? false
        app = (try? c.decodeIfPresent(String.self, forKey: .app)).flatMap(MeetingApp.init(rawValue:))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(scene, forKey: .scene)
        try c.encode(tags, forKey: .tags)
        try c.encode(microphone, forKey: .microphone)
        try c.encode(language, forKey: .language)
        try c.encode(translate, forKey: .translate)
        try c.encodeIfPresent(app, forKey: .app)
    }
}

public enum MeetingFile: String, CaseIterable, Sendable {
    case meta = "meeting.json"
    case liveTranscript = "transcript.live.jsonl"
    case transcript = "transcript.jsonl"
    case transcriptText = "transcript.txt"
    case audioMic = "audio-mic.caf"
    case audioRemote = "audio-remote.caf"
    /// 前の版が作った議事録。題を一覧に出すためだけに読む
    case minutes = "minutes.json"
    case chat = "chat.jsonl"
    case liveTranslation = "translation.live.jsonl"
    case translation = "translation.jsonl"
    case transcriptEdits = "transcript.edits.json"
    /// 最後に探した誤りの候補（開き直しても Claude を呼ばないため）
    case glossaryCandidates = "glossary-suggestions.json"
    /// 話者ごとの声の特徴（数だけ。音声には戻せない）と、自分を選んだ結果
    case voices = "voices.json"

    public static let audio: [MeetingFile] = [.audioMic, .audioRemote]
}

public enum AudioTrack: String, Codable, CaseIterable, Sendable {
    case mic
    case remote

    public var file: MeetingFile {
        switch self {
        case .mic: .audioMic
        case .remote: .audioRemote
        }
    }

    public func channel(in scene: MeetingScene) -> Channel {
        switch self {
        case .mic: scene.microphoneChannel
        case .remote: .remote
        }
    }

    public static func tracks(for scene: MeetingScene) -> [AudioTrack] {
        scene.capturesRemote ? [.mic, .remote] : [.mic]
    }
}

public enum FinalizeState: Codable, Equatable, Sendable {
    case pending
    case running
    case done
    case failed(FinalizeFailure)
}

public struct MeetingMeta: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var setup: MeetingSetup
    public var startedAt: Date
    public var endedAt: Date?
    public var finalize: FinalizeState
    public var audioNoticeAt: Date?
    public var speakerNames: SpeakerNames
    public var costUSD: Double
    /// 前の版で取り込んだファイルの名前（一覧の題に使う）
    public var importedFrom: String?
    public var title: String?
    public var recordedUntil: Date?
    /// 声で自動に「自分」と付けた話者（名前が「自分」のままの間だけ自動の印を出す）
    public var voiceSelf: SpeakerLabel?

    public init(
        id: String, setup: MeetingSetup, startedAt: Date, endedAt: Date? = nil, finalize: FinalizeState = .pending,
        audioNoticeAt: Date? = nil, speakerNames: SpeakerNames = SpeakerNames(),
        costUSD: Double = 0, importedFrom: String? = nil, title: String? = nil, recordedUntil: Date? = nil,
        voiceSelf: SpeakerLabel? = nil
    ) {
        self.id = id
        self.setup = setup
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.finalize = finalize
        self.audioNoticeAt = audioNoticeAt
        self.speakerNames = speakerNames
        self.costUSD = costUSD
        self.importedFrom = importedFrom
        self.title = MeetingTitle.normalize(title)
        self.recordedUntil = recordedUntil
        self.voiceSelf = voiceSelf
    }

    /// 声で自動に付けた「自分」がまだ残っている
    public var automaticSelf: SpeakerLabel? {
        guard let voiceSelf, VoiceSelfNaming.isSelf(speakerNames.names[voiceSelf]) else { return nil }
        return voiceSelf
    }

    enum CodingKeys: String, CodingKey {
        case id, setup, startedAt, endedAt, finalize, audioNoticeAt, speakerNames, costUSD, importedFrom, title, recordedUntil, voiceSelf
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            setup: try c.decode(MeetingSetup.self, forKey: .setup),
            startedAt: try c.decode(Date.self, forKey: .startedAt),
            endedAt: try c.decodeIfPresent(Date.self, forKey: .endedAt),
            finalize: try c.decode(FinalizeState.self, forKey: .finalize),
            audioNoticeAt: try c.decodeIfPresent(Date.self, forKey: .audioNoticeAt),
            speakerNames: try c.decodeIfPresent(SpeakerNames.self, forKey: .speakerNames) ?? SpeakerNames(),
            costUSD: try c.decodeIfPresent(Double.self, forKey: .costUSD).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0,
            importedFrom: try c.decodeIfPresent(String.self, forKey: .importedFrom),
            title: try? c.decodeIfPresent(String.self, forKey: .title),
            recordedUntil: try? c.decodeIfPresent(Date.self, forKey: .recordedUntil),
            voiceSelf: (try? c.decodeIfPresent(SpeakerLabel.self, forKey: .voiceSelf)) ?? nil
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(setup, forKey: .setup)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(endedAt, forKey: .endedAt)
        try c.encode(finalize, forKey: .finalize)
        try c.encodeIfPresent(audioNoticeAt, forKey: .audioNoticeAt)
        if !speakerNames.isEmpty { try c.encode(speakerNames, forKey: .speakerNames) }
        if costUSD > 0 { try c.encode(costUSD, forKey: .costUSD) }
        try c.encodeIfPresent(importedFrom, forKey: .importedFrom)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(recordedUntil, forKey: .recordedUntil)
        try c.encodeIfPresent(voiceSelf, forKey: .voiceSelf)
    }

    public mutating func addCost(_ usd: Double) {
        if usd.isFinite, usd > 0 { costUSD += usd }
    }

    public static func encode(_ meta: MeetingMeta) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(meta)
    }

    public static func decode(_ data: Data) throws -> MeetingMeta {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MeetingMeta.self, from: data)
    }
}

public struct MeetingSummary: Equatable, Sendable, Identifiable {
    public var meta: MeetingMeta
    public var hasAudio: Bool
    public var minutesTitle: String?

    public var id: String { meta.id }

    public init(meta: MeetingMeta, hasAudio: Bool, minutesTitle: String? = nil) {
        self.meta = meta
        self.hasAudio = hasAudio
        self.minutesTitle = minutesTitle
    }

    public func displayTitle(timeZone: TimeZone = .current) -> String {
        MeetingTitle.display(meta, minutesTitle: minutesTitle, timeZone: timeZone)
    }

    public var needsFinalize: Bool {
        hasAudio && meta.finalize != .done
    }

    public var lostAudioBeforeFinalize: Bool {
        guard !hasAudio else { return false }
        switch meta.finalize {
        case .pending, .running: return true
        case .done, .failed: return false
        }
    }
}

extension MeetingMeta {
    public func recovered(audioSeconds: Double?) -> MeetingMeta? {
        var meta = self
        if meta.endedAt == nil {
            let seconds = audioSeconds.map { $0.isFinite ? max(0, $0) : 0 } ?? 0
            let fromAudio = startedAt.addingTimeInterval(seconds)
            meta.endedAt = recordedUntil.map { max($0, fromAudio) } ?? fromAudio
        }
        if meta.finalize == .running { meta.finalize = .pending }
        return meta == self ? nil : meta
    }
}

public enum MeetingFolderName {
    public static func make(date: Date, timeZone: TimeZone = .current, taken: Set<String> = []) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let base = String(format: "%04d-%02d-%02d_%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    public static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "-" || $0 == "_") }
    }
}

public enum DiskSpaceRule {
    public static let minimumFreeBytes: Int64 = 2_000_000_000

    public static func allowsStart(freeBytes: Int64) -> Bool {
        freeBytes >= minimumFreeBytes
    }
}
