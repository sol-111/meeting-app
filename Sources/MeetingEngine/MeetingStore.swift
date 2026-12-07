import AppLogging
@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
import Synchronization
import TranscriptDomain

public struct MeetingStore: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case invalidID
        case notFound
        case write
        case busy
        case invalidTag
        case unreadable
        case trashUnavailable
    }

    private static let log = AppLog.logger("MeetingStore")
    private static let metaLock = Mutex(())

    public let root: URL
    private let trash: @Sendable (URL) throws -> Void

    public init(root: URL, trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.root = root
        self.trash = trash
    }

    public func folder(_ id: String) throws(Failure) -> URL {
        guard MeetingFolderName.isValid(id) else { throw .invalidID }
        return root.appending(path: id, directoryHint: .isDirectory)
    }

    public func url(_ id: String, _ file: MeetingFile) throws(Failure) -> URL {
        try folder(id).appending(path: file.rawValue, directoryHint: .notDirectory)
    }

    public func create(setup: MeetingSetup, at date: Date, timeZone: TimeZone = .current) throws(Failure) -> MeetingMeta {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            Self.log.error("会議の置き場を作れません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
        let taken = Set(existingIDs())
        let id = MeetingFolderName.make(date: date, timeZone: timeZone, taken: taken)
        let dir = try folder(id)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        } catch {
            Self.log.error("会議フォルダを作れません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
        var meta = MeetingMeta(id: id, setup: setup, startedAt: date)
        try save(meta)
        meta.speakerNames.selfName = preferences().selfName
        return meta
    }

    public func save(_ meta: MeetingMeta) throws(Failure) {
        try Self.metaLock.withLock { _ throws(Failure) in try writeMeta(meta) }
    }

    private func writeMeta(_ meta: MeetingMeta) throws(Failure) {
        let target = try url(meta.id, .meta)
        do {
            try MeetingMeta.encode(meta).write(to: target, options: .atomic)
        } catch {
            Self.log.error("会議の記録を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func meta(_ id: String) throws(Failure) -> MeetingMeta {
        try meta(id, selfName: preferences().selfName)
    }

    /// 読んだ記録に設定の自分の名前を入れる（記録には書かない。多くの会議を読むときは 1 度だけ設定を読んで渡す）
    private func meta(_ id: String, selfName: String?) throws(Failure) -> MeetingMeta {
        let source = try url(id, .meta)
        do {
            var meta = try MeetingMeta.decode(Data(contentsOf: source))
            meta.speakerNames.selfName = selfName
            return meta
        } catch {
            throw .notFound
        }
    }

    public func update(_ id: String, _ change: (inout MeetingMeta) -> Void) throws(Failure) -> MeetingMeta {
        try Self.metaLock.withLock { _ throws(Failure) -> MeetingMeta in
            let selfName = preferences().selfName
            var meta = try self.meta(id, selfName: selfName)
            change(&meta)
            try writeMeta(meta)
            // 名前を丸ごと差し替えても、読む側には設定の自分の名前を入れて返す
            meta.speakerNames.selfName = selfName
            return meta
        }
    }

    public func list() -> [MeetingSummary] {
        let selfName = preferences().selfName
        return existingIDs().compactMap { id in
            do {
                let meta = try self.meta(id, selfName: selfName)
                return MeetingSummary(meta: meta, hasAudio: hasAudio(id), minutesTitle: minutesTitle(id))
            } catch {
                Self.log.warning("会議の記録を読めないフォルダを飛ばしました")
                return nil
            }
        }
        .sorted { ($0.meta.startedAt, $0.id) > ($1.meta.startedAt, $1.id) }
    }

    public func delete(_ id: String, permanently: Bool = false) throws(Failure) {
        let dir = try folder(id)
        guard FileManager.default.fileExists(atPath: dir.path) else { throw .notFound }
        if !permanently {
            do {
                try trash(dir)
                return
            } catch {
                Self.log.error("会議フォルダをゴミ箱に入れられません: \(String(describing: type(of: error)), privacy: .public)")
                throw .trashUnavailable
            }
        }
        do {
            try FileManager.default.removeItem(at: dir)
        } catch {
            Self.log.error("会議フォルダを消せません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func hasAudio(_ id: String) -> Bool {
        MeetingFile.audio.contains { file in
            (try? url(id, file)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    public func audioSeconds(_ id: String) -> Double? {
        let lengths = MeetingFile.audio.compactMap { file -> Double? in
            guard let target = try? url(id, file), FileManager.default.fileExists(atPath: target.path) else { return nil }
            do {
                let audio = try AVAudioFile(forReading: target)
                let rate = audio.fileFormat.sampleRate
                return rate > 0 ? Double(audio.length) / rate : nil
            } catch {
                Self.log.warning("音声の長さを読めません: \(String(describing: type(of: error)), privacy: .public)")
                return nil
            }
        }
        return lengths.max()
    }

    public func deleteAudio(_ id: String) throws(Failure) {
        for file in MeetingFile.audio {
            let target = try url(id, file)
            guard FileManager.default.fileExists(atPath: target.path) else { continue }
            do {
                try FileManager.default.removeItem(at: target)
            } catch {
                Self.log.error("音声を消せません: \(String(describing: type(of: error)), privacy: .public)")
                throw .write
            }
        }
    }

    public func appendLine(_ line: String, to id: String, _ file: MeetingFile) throws(Failure) {
        let target = try url(id, file)
        let data = Data((line + "\n").utf8)
        do {
            if !FileManager.default.fileExists(atPath: target.path) {
                try data.write(to: target)
                return
            }
            let handle = try FileHandle(forWritingTo: target)
            defer {
                do { try handle.close() } catch { Self.log.warning("ファイルを閉じられません: \(String(describing: type(of: error)), privacy: .public)") }
            }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            Self.log.error("\(file.rawValue, privacy: .public) に書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func appendLines(_ lines: [String], to id: String, _ file: MeetingFile) throws(Failure) {
        guard !lines.isEmpty else { return }
        try appendLine(lines.joined(separator: "\n"), to: id, file)
    }

    public func translations(_ id: String, source: TranscriptSource) -> [UUID: String] {
        guard let target = try? url(id, source.translationFile), FileManager.default.fileExists(atPath: target.path) else { return [:] }
        do {
            let (translations, dropped) = TranslationLog.parse(String(decoding: try Data(contentsOf: target), as: UTF8.self))
            if dropped > 0 { Self.log.warning("訳の読めない行を \(dropped, privacy: .public) 行飛ばしました") }
            return translations
        } catch {
            Self.log.error("訳を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return [:]
        }
    }

    public func write(_ data: Data, to id: String, _ file: MeetingFile) throws(Failure) {
        let target = try url(id, file)
        do {
            try data.write(to: target, options: .atomic)
        } catch {
            Self.log.error("\(file.rawValue, privacy: .public) に書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func read(_ id: String, _ file: MeetingFile) throws(Failure) -> Data {
        let source = try url(id, file)
        do {
            return try Data(contentsOf: source)
        } catch {
            throw .notFound
        }
    }

    public func transcript(_ id: String) throws -> [Utterance] {
        for file in [MeetingFile.transcript, .liveTranscript] {
            let source = try url(id, file)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            return editedForReading(id, try TranscriptLog.parse(String(decoding: try Data(contentsOf: source), as: UTF8.self))).utterances
        }
        return []
    }

    public func transcript(_ id: String, source: TranscriptSource) throws -> [Utterance] {
        try editedTranscript(id, source: source).utterances
    }

    public func editedTranscript(_ id: String, source: TranscriptSource) throws -> TranscriptEdits.Applied {
        editedForReading(id, try rawTranscript(id, source: source))
    }

    public func rawTranscript(_ id: String, source: TranscriptSource) throws -> [Utterance] {
        let target = try url(id, source == .final ? .transcript : .liveTranscript)
        guard FileManager.default.fileExists(atPath: target.path) else { return [] }
        return try TranscriptLog.parse(String(decoding: try Data(contentsOf: target), as: UTF8.self))
    }

    public func transcriptEdits(_ id: String) throws -> TranscriptEdits {
        guard exists(id, .transcriptEdits) else { return TranscriptEdits() }
        return try TranscriptEdits.decode(try read(id, .transcriptEdits))
    }

    public func writeTranscriptEdits(_ id: String, _ edits: TranscriptEdits) throws(Failure) {
        let data: Data
        do {
            data = try JSONEncoder().encode(edits)
        } catch {
            Self.log.error("文字起こしの直しを書けません")
            throw .write
        }
        try write(data, to: id, .transcriptEdits)
    }

    private func editedForReading(_ id: String, _ utterances: [Utterance]) -> TranscriptEdits.Applied {
        do {
            return try transcriptEdits(id).apply(utterances)
        } catch {
            Self.log.error("文字起こしの直しを読めないので、直しなしで読みます")
            return TranscriptEdits.Applied(utterances: utterances)
        }
    }

    public func writeTranscriptText(_ meta: MeetingMeta) throws(Failure) {
        let utterances: [Utterance]
        do {
            utterances = try transcript(meta.id)
        } catch {
            Self.log.error("書き起こしを読めません")
            throw .notFound
        }
        var names = meta.speakerNames
        names.selfName = preferences().selfName
        let text = TranscriptLog.minutesText(glossaryReplace(for: meta.setup.tags).apply(utterances), naming: currentSource(meta.id).naming, names: names)
        try write(Data(text.utf8), to: meta.id, .transcriptText)
    }

    public func currentSource(_ id: String) -> TranscriptSource {
        exists(id, .transcript) ? .final : .live
    }

    public func exists(_ id: String, _ file: MeetingFile) -> Bool {
        (try? url(id, file)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// 前の版が作った議事録の題（一覧の題に使う。議事録の他の中身は読まない）
    private func minutesTitle(_ id: String) -> String? {
        guard exists(id, .minutes) else { return nil }
        struct Legacy: Decodable { var title: String? }
        do {
            return try JSONDecoder().decode(Legacy.self, from: read(id, .minutes)).title
        } catch {
            Self.log.warning("前の版の議事録の題を読めません")
            return nil
        }
    }

    public var tagsURL: URL {
        root.appending(path: "tags.json", directoryHint: .notDirectory)
    }

    public func customTags() -> [String] {
        guard FileManager.default.fileExists(atPath: tagsURL.path) else { return [] }
        do {
            let (tags, dropped) = try MeetingTagFile.decode(Data(contentsOf: tagsURL))
            if dropped > 0 { Self.log.warning("タグの置き場から使えない名前を \(dropped, privacy: .public) 件飛ばしました") }
            return tags
        } catch {
            Self.log.error("タグの置き場を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return []
        }
    }

    public func addTag(_ text: String) throws(Failure) -> [String] {
        guard let name = MeetingTags.normalize(text) else { throw .invalidTag }
        let current = customTags()
        let next = MeetingTags.adding(name, to: current)
        guard next != current else { return current }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try MeetingTagFile.encode(next).write(to: tagsURL, options: .atomic)
        } catch {
            Self.log.error("タグを書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
        return next
    }

    public var preferencesURL: URL {
        root.appending(path: "preferences.json", directoryHint: .notDirectory)
    }

    /// 自分のアイコン（置き場の根の `profile/avatar.jpg`。256×256 の JPEG、写真の付帯情報なし）
    public var avatarURL: URL {
        root.appending(path: "profile", directoryHint: .isDirectory).appending(path: "avatar.jpg", directoryHint: .notDirectory)
    }

    public func avatar() -> Data? {
        try? Data(contentsOf: avatarURL)
    }

    public func saveAvatar(_ data: Data) throws(Failure) {
        do {
            try FileManager.default.createDirectory(at: avatarURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: avatarURL, options: .atomic)
        } catch {
            Self.log.error("自分のアイコンを書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func removeAvatar() throws(Failure) {
        guard FileManager.default.fileExists(atPath: avatarURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: avatarURL)
        } catch {
            Self.log.error("自分のアイコンを消せません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public func preferences() -> MeetingPreferences {
        guard FileManager.default.fileExists(atPath: preferencesURL.path) else { return MeetingPreferences() }
        do {
            return try MeetingPreferences.decode(Data(contentsOf: preferencesURL))
        } catch {
            Self.log.error("開始の選択を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return MeetingPreferences()
        }
    }

    public func updatePreferences(_ change: (inout MeetingPreferences) -> Void) throws(Failure) {
        var next = preferences()
        change(&next)
        try savePreferences(next)
    }

    public func savePreferences(_ preferences: MeetingPreferences) throws(Failure) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try MeetingPreferences.encode(preferences).write(to: preferencesURL, options: .atomic)
        } catch {
            Self.log.error("開始の選択を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public var glossaryURL: URL {
        root.appending(path: "glossary.json", directoryHint: .notDirectory)
    }

    public func glossary() throws(Failure) -> Glossary {
        guard FileManager.default.fileExists(atPath: glossaryURL.path) else { return Glossary() }
        do {
            let (glossary, dropped) = try Glossary.decode(Data(contentsOf: glossaryURL))
            if dropped > 0 { Self.log.warning("用語の辞書から使えない語を \(dropped, privacy: .public) 件飛ばしました") }
            return glossary
        } catch {
            Self.log.error("用語の辞書を読めません: \(String(describing: type(of: error)), privacy: .public)")
            throw .unreadable
        }
    }

    public func glossaryReplace(for tags: [String]) -> GlossaryReplace {
        GlossaryReplace(glossaryEntries(for: tags))
    }

    public func glossaryEntries(for tags: [String]) -> [GlossaryEntry] {
        do {
            return try glossary().entries(for: tags)
        } catch {
            return []
        }
    }

    public func saveGlossary(_ glossary: Glossary) throws(Failure) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Glossary.encode(glossary).write(to: glossaryURL, options: .atomic)
        } catch {
            Self.log.error("用語の辞書を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public var glossaryIgnoredURL: URL {
        root.appending(path: "glossary-ignored.json", directoryHint: .notDirectory)
    }

    /// 誤りの候補で「今後出さない」にした表記。読めなければ空（何も外さない）
    public func glossaryIgnored() -> [String] {
        guard let data = try? Data(contentsOf: glossaryIgnoredURL) else { return [] }
        return GlossaryIgnoreList.decode(data)
    }

    public func addGlossaryIgnored(_ word: String) throws(Failure) {
        let words = GlossaryIgnoreList.adding(word, to: glossaryIgnored())
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try GlossaryIgnoreList.encode(words).write(to: glossaryIgnoredURL, options: .atomic)
        } catch {
            Self.log.error("今後出さない語を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    public var voiceProfileURL: URL {
        root.appending(path: "voiceprints.json", directoryHint: .notDirectory)
    }

    /// 覚えた自分の声。無い・読めなければ空（見分けるのは入、声は無し）
    public func voiceProfile() -> VoiceProfile {
        guard let data = try? Data(contentsOf: voiceProfileURL) else { return VoiceProfile() }
        do {
            return try VoiceJSON.decode(VoiceProfile.self, data)
        } catch {
            Self.log.error("覚えた声を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return VoiceProfile()
        }
    }

    public func saveVoiceProfile(_ profile: VoiceProfile) throws(Failure) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try VoiceJSON.encode(profile).write(to: voiceProfileURL, options: .atomic)
        } catch {
            Self.log.error("覚えた声を書けません: \(String(describing: type(of: error)), privacy: .public)")
            throw .write
        }
    }

    private static let voiceLock = Mutex(())

    /// 読んで変えて書く（会議の確定と設定の窓が同時に書いても失わない）
    @discardableResult
    public func updateVoiceProfile(_ change: (inout VoiceProfile) -> Void) throws(Failure) -> VoiceProfile {
        try Self.voiceLock.withLock { _ throws(Failure) in
            var profile = voiceProfile()
            change(&profile)
            try saveVoiceProfile(profile)
            return profile
        }
    }

    /// 会議の話者ごとの声の特徴（無い・読めなければ nil）
    public func meetingVoices(_ id: String) -> MeetingVoices? {
        guard exists(id, .voices), let data = try? read(id, .voices) else { return nil }
        return try? VoiceJSON.decode(MeetingVoices.self, data)
    }

    public func writeMeetingVoices(_ id: String, _ voices: MeetingVoices) throws(Failure) {
        let data: Data
        do { data = try VoiceJSON.encode(voices) } catch { throw .write }
        try write(data, to: id, .voices)
    }

    /// 最後に探した誤りの候補（無い・読めなければ nil）
    public func glossaryCandidates(_ id: String) -> GlossaryCandidateSet? {
        guard exists(id, .glossaryCandidates), let data = try? read(id, .glossaryCandidates) else { return nil }
        return GlossaryCandidates.decode(data)
    }

    public func freeBytes() -> Int64? {
        var probe = root
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        do {
            let values = try probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values.volumeAvailableCapacityForImportantUsage
        } catch {
            Self.log.warning("ディスクの空きを読めません: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    private func existingIDs() -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: root.path).filter(MeetingFolderName.isValid)
        } catch {
            return []
        }
    }
}
