import AppLogging
import Foundation
import MeetingDomain

/// 横断検索（docs/decisions/2026-11-30_meeting-minutes.md「横断検索」）。会議ごとに揃えた中身を、元のファイルが変わるまで持っておく
/// （打つたびに全部の文字起こしを読み直さない）。録音を止めないように、`MeetingCoordinator` とは別の actor で回す
public actor MeetingSearchIndex {
    private static let log = AppLog.logger("MeetingSearch")

    /// 揃え直すかを決める、元のファイルの更新時刻
    struct Signature: Equatable {
        var files: [Date?]
    }

    private let store: MeetingStore
    private var cache: [String: (signature: Signature, indexed: MeetingSearch.Indexed)] = [:]
    /// 中身に効くファイル（文字起こし・その直し・記録〔タグ・名前〕）
    static let files: [MeetingFile] = [.meta, .transcript, .liveTranscript, .transcriptEdits]

    public init(store: MeetingStore) {
        self.store = store
    }

    public func search(_ query: MeetingSearchQuery, now: Date) -> [MeetingSearchHit] {
        guard !query.isEmpty else { return [] }
        let glossary: Glossary
        do {
            glossary = try store.glossary()
        } catch {
            glossary = Glossary()
        }
        let glossaryDate = modified(store.glossaryURL)
        let candidates = store.list().filter { MeetingSearch.passes(query, tags: $0.meta.setup.tags, startedAt: $0.meta.startedAt, now: now) }
        let documents = candidates.map { indexed($0.meta, glossary: glossary, glossaryDate: glossaryDate) }
        // 消した会議の分を捨てる
        cache = cache.filter { store.exists($0.key, .meta) }
        return MeetingSearch.search(query, in: documents, glossary: glossary, now: now)
    }

    /// 揃えた中身（変わっていなければ持っているもの）
    private func indexed(_ meta: MeetingMeta, glossary: Glossary, glossaryDate: Date?) -> MeetingSearch.Indexed {
        let signature = Signature(files: Self.files.map { file in (try? store.url(meta.id, file)).flatMap(modified) } + [glossaryDate])
        if let hit = cache[meta.id], hit.signature == signature { return hit.indexed }
        let source = store.currentSource(meta.id)
        let lines: [NumberedLine]
        do {
            lines = LineNumbering.numbered(GlossaryReplace(glossary.entries(for: meta.setup.tags)).apply(try store.transcript(meta.id, source: source)))
        } catch {
            Self.log.error("書き起こしを読めないので、題だけを探します")
            lines = []
        }
        let indexed = MeetingSearch.Indexed(MeetingSearchDocument(
            meetingID: meta.id, startedAt: meta.startedAt, tags: meta.setup.tags, lines: lines, meetingTitle: meta.title
        ))
        cache[meta.id] = (signature, indexed)
        return indexed
    }

    private func modified(_ url: URL) -> Date? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        } catch {
            Self.log.warning("ファイルの更新時刻を読めません")
            return nil
        }
    }
}
