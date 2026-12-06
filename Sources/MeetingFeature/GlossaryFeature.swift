import AppLogging
import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain

/// 用語の辞書（設定の窓と、会議の画面の「辞書に足す」。docs/decisions/2026-11-30_meeting-minutes.md「3. 用語の辞書」）
@Reducer
public struct GlossaryFeature: Sendable {
    private static let log = AppLog.logger("GlossaryFeature")

    /// 語を直す欄を開いた所
    public enum Origin: Equatable, Sendable {
        case settings
        case transcript
    }

    /// 足す・直している語
    public struct Draft: Equatable, Sendable {
        public var origin: Origin
        public var scope: GlossaryScope
        /// 選べる欄（会議の画面からは全体と、その会議のタグ）
        public var scopes: [GlossaryScope]
        /// 直す前の表記（新しい語なら nil）
        public var previous: String?
        public var term: String
        /// 誤りの形（読点・カンマ・改行で区切る）
        public var variants: String

        public init(origin: Origin, scope: GlossaryScope, scopes: [GlossaryScope], previous: String? = nil, term: String = "", variants: String = "") {
            self.origin = origin
            self.scope = scope
            self.scopes = scopes
            self.previous = previous
            self.term = term
            self.variants = variants
        }

        /// 保存する語（表記が使えなければ nil）
        public var entry: GlossaryEntry? {
            GlossaryEntry.normalized(term: term, variants: Glossary.parseVariants(variants))
        }
    }

    /// 設定の窓の表の 1 行（語と、効く範囲）
    public struct Row: Equatable, Sendable, Identifiable {
        public var entry: GlossaryEntry
        public var scope: GlossaryScope

        public var id: String {
            switch scope {
            case .global: "global|\(entry.term)"
            case let .tag(name): "tag:\(name)|\(entry.term)"
            }
        }

        public init(entry: GlossaryEntry, scope: GlossaryScope) {
            self.entry = entry
            self.scope = scope
        }
    }

    /// 設定の窓の下の短い知らせ（元に戻すと、変える前の辞書に戻す）
    public struct Toast: Equatable, Sendable, Identifiable {
        public enum Message: Equatable, Sendable {
            case removed(String)
            case moved(String, GlossaryScope)
            /// 表の「＋」で誤りの形を 1 つ足した（誤りの形、正しい表記）
            case variantAdded(String, String)
            case restored
        }

        public var id: Int
        public var message: Message
        /// 変える前の辞書（nil なら元に戻せない）
        public var previous: Glossary?

        public init(id: Int, message: Message, previous: Glossary? = nil) {
            self.id = id
            self.message = message
            self.previous = previous
        }
    }

    @ObservableState
    public struct State: Equatable {
        public var glossary = Glossary()
        public var loaded = false
        /// 置き場を読めなかった（直させない）
        public var loadFailed = false
        public var customTags: [String] = []
        public var draft: Draft?
        public var banner: MeetingText?
        /// 設定の窓の表の絞り込み（語の検索と、効く範囲。nil ならすべて）
        public var query = ""
        public var filter: GlossaryScope?
        public var toast: Toast?
        var toastSerial = 0

        public init() {}

        /// 表に並べる行（全体のあとにタグの順。検索は正しい表記と誤りの形のどちらかに含むもの）
        public var rows: [Row] {
            let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
            return allRows.filter { row in
                (filter == nil || filter == row.scope)
                    && words.allSatisfy { word in
                        row.entry.term.localizedCaseInsensitiveContains(word) || row.entry.variants.contains { $0.localizedCaseInsensitiveContains(word) }
                    }
            }
        }

        public var allRows: [Row] {
            scopes.flatMap { scope in glossary.entries(in: scope).map { Row(entry: $0, scope: scope) } }
        }

        /// 効く範囲を選べる（タグがある）。無ければ列も絞り込みも出さない
        public var showsScopes: Bool { scopes.count > 1 }

        /// 欄に並べるタグ（選べるタグと、辞書にだけ残っているタグ）
        public var tags: [String] {
            let available = MeetingTags.available(custom: customTags)
            return available + Set(glossary.tags.keys).subtracting(available).sorted()
        }

        public var scopes: [GlossaryScope] { [.global] + tags.map(GlossaryScope.tag) }

        public var canEdit: Bool { loaded && !loadFailed }
    }

    public enum Action: Sendable {
        case task
        case loaded(Glossary)
        case loadFailed
        case tagsLoaded(custom: [String])
        case queryChanged(String)
        case filterChanged(GlossaryScope?)
        case addTapped
        case editTapped(String, GlossaryScope)
        case deleteTapped(String, GlossaryScope)
        /// 表の「効く範囲」で語を別の欄へ移す
        case scopeChangeTapped(String, from: GlossaryScope, to: GlossaryScope)
        /// 表の「＋」で、その語に誤りの形を 1 つ足す
        case variantAddSubmitted(term: String, scope: GlossaryScope, text: String)
        case changed(Glossary, Toast.Message, previous: Glossary?)
        case toastDismissed(Int)
        case undoTapped(Int)
        /// 会議の画面の文字起こしで選んだ語を誤りの形にして開く
        case addFromTranscript(variant: String, tags: [String])
        case suggestionTapped(term: String, tags: [String])
        case loadIfNeeded
        case draftScopeChanged(GlossaryScope)
        case draftTermChanged(String)
        case draftVariantsChanged(String)
        case draftCancelled
        case draftSaveTapped
        case saved(Glossary)
        case saveFailed
        case bannerDismissed
    }

    @Dependency(\.meeting) var meeting

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return .run { [meeting] send in
                    await send(await Self.read(meeting))
                    await send(.tagsLoaded(custom: await meeting.customTags()))
                }

            case let .loaded(glossary):
                state.glossary = glossary
                state.loaded = true
                state.loadFailed = false
                return .none

            case .loadFailed:
                state.loaded = true
                state.loadFailed = true
                state.banner = .glossaryLoadFailed
                return .none

            case let .tagsLoaded(custom):
                state.customTags = custom
                return .none

            case let .queryChanged(text):
                state.query = text
                return .none

            case let .filterChanged(scope):
                state.filter = scope
                return .none

            case .addTapped:
                guard state.canEdit else { return .none }
                let scope = state.filter.flatMap { state.scopes.contains($0) ? $0 : nil } ?? .global
                state.draft = Draft(origin: .settings, scope: scope, scopes: state.scopes)
                return .none

            case let .editTapped(term, scope):
                guard state.canEdit, let entry = state.glossary.entries(in: scope).first(where: { $0.term == term }) else { return .none }
                // 効く範囲は表の列で変える（ここで変えると前の欄に語が残る）
                state.draft = Draft(
                    origin: .settings, scope: scope, scopes: [scope], previous: entry.term,
                    term: entry.term, variants: entry.variants.joined(separator: "、")
                )
                return .none

            case let .deleteTapped(term, scope):
                guard state.canEdit, state.glossary.entries(in: scope).contains(where: { $0.term == term }) else { return .none }
                let previous = state.glossary
                return change(.removed(term), previous: previous) { meeting in try await meeting.removeGlossaryEntry(term, scope) }

            case let .scopeChangeTapped(term, from, to):
                guard state.canEdit, from != to, state.scopes.contains(to),
                      state.glossary.entries(in: from).contains(where: { $0.term == term }) else { return .none }
                let previous = state.glossary
                return change(.moved(term, to), previous: previous) { meeting in try await meeting.moveGlossaryEntry(term, from, to) }

            case let .variantAddSubmitted(term, scope, text):
                guard state.canEdit, let entry = state.glossary.entries(in: scope).first(where: { $0.term == term }),
                      let word = Glossary.normalizeWord(text),
                      let next = GlossaryEntry.normalized(term: term, variants: entry.variants + [word]),
                      next.variants.count > entry.variants.count else { return .none }
                let previous = state.glossary
                return change(.variantAdded(word, term), previous: previous) { meeting in try await meeting.upsertGlossaryEntry(next, scope, term) }

            case let .changed(glossary, message, previous):
                state.glossary = glossary
                state.toastSerial += 1
                state.toast = Toast(id: state.toastSerial, message: message, previous: previous)
                return .none

            case let .toastDismissed(id):
                if state.toast?.id == id { state.toast = nil }
                return .none

            case let .undoTapped(id):
                guard state.canEdit, let toast = state.toast, toast.id == id, let previous = toast.previous else { return .none }
                state.toast = nil
                return change(.restored, previous: nil) { meeting in try await meeting.restoreGlossary(previous) }

            case let .addFromTranscript(variant, tags):
                let scopes = [GlossaryScope.global] + tags.map(GlossaryScope.tag)
                let text = variant.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                state.draft = Draft(origin: .transcript, scope: .global, scopes: scopes, variants: text)
                return state.loaded && !state.loadFailed ? .none : load()

            case let .suggestionTapped(term, tags):
                let scopes = [GlossaryScope.global] + tags.map(GlossaryScope.tag)
                state.draft = Draft(origin: .transcript, scope: tags.first.map(GlossaryScope.tag) ?? .global, scopes: scopes, term: term)
                return state.loaded && !state.loadFailed ? .none : load()

            case .loadIfNeeded:
                return state.loaded ? .none : load()

            case let .draftScopeChanged(scope):
                guard state.draft?.scopes.contains(scope) == true else { return .none }
                state.draft?.scope = scope
                return .none

            case let .draftTermChanged(text):
                state.draft?.term = text
                return .none

            case let .draftVariantsChanged(text):
                state.draft?.variants = text
                return .none

            case .draftCancelled:
                state.draft = nil
                return .none

            case .draftSaveTapped:
                guard state.canEdit, let draft = state.draft, let entry = draft.entry else { return .none }
                return save { meeting in try await meeting.upsertGlossaryEntry(entry, draft.scope, draft.previous) }

            case let .saved(glossary):
                state.glossary = glossary
                state.draft = nil
                return .none

            case .saveFailed:
                state.banner = .glossarySaveFailed
                return .none

            case .bannerDismissed:
                state.banner = nil
                return .none
            }
        }
    }

    private func load() -> Effect<Action> {
        .run { [meeting] send in
            await send(await Self.read(meeting))
        }
    }

    private static func read(_ meeting: MeetingClient) async -> Action {
        do {
            return .loaded(try await meeting.glossary())
        } catch {
            log.error("用語の辞書を読めません: \(String(describing: type(of: error)), privacy: .public)")
            return .loadFailed
        }
    }

    /// 書いて、知らせを出す（開いている会議は MeetingFeature が `changed` を見て読み直す）。直している語は閉じない
    private func change(
        _ message: Toast.Message, previous: Glossary?, _ write: @escaping @Sendable (MeetingClient) async throws -> Glossary
    ) -> Effect<Action> {
        .run { [meeting] send in
            do {
                await send(.changed(try await write(meeting), message, previous: previous))
            } catch {
                Self.log.error("用語の辞書を書けません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.saveFailed)
            }
        }
    }

    private func save(_ write: @escaping @Sendable (MeetingClient) async throws -> Glossary) -> Effect<Action> {
        .run { [meeting] send in
            do {
                await send(.saved(try await write(meeting)))
            } catch {
                Self.log.error("用語の辞書を書けません: \(String(describing: type(of: error)), privacy: .public)")
                await send(.saveFailed)
            }
        }
    }
}
