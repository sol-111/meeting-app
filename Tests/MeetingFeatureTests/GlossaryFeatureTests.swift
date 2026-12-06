import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private struct Broken: Error {}

@MainActor
@Suite struct GlossaryFeatureTests {
    let base = Glossary(global: [GlossaryEntry(term: "Claude", variants: ["クロード"])], tags: ["古いタグ": [GlossaryEntry(term: "X")]])

    @Test func 開くと辞書とタグを読み表に全体のあとタグの順で並べる() async {
        let base = self.base
        let store = TestStore(initialState: GlossaryFeature.State()) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.glossary = { base }
            $0.meeting.customTags = { ["定例"] }
        }
        await store.send(.task)
        await store.receive(\.loaded) { $0.glossary = base; $0.loaded = true }
        await store.receive(\.tagsLoaded) { $0.customTags = ["定例"] }
        #expect(store.state.tags == ["定例", "古いタグ"])
        #expect(store.state.scopes == [.global, .tag("定例"), .tag("古いタグ")])
        #expect(store.state.showsScopes)
        #expect(store.state.rows.map(\.id) == ["global|Claude", "tag:古いタグ|X"])
        #expect(store.state.rows.map(\.scope) == [.global, .tag("古いタグ")])
    }

    @Test func タグが無ければ効く範囲を出さない() {
        var state = GlossaryFeature.State()
        state.glossary = Glossary(global: [GlossaryEntry(term: "A")])
        #expect(state.scopes == [.global])
        #expect(!state.showsScopes)
        #expect(state.rows.map(\.entry.term) == ["A"])
    }

    @Test func 検索は正しい表記と誤りの形に当たり範囲でも絞れる() async {
        var state = GlossaryFeature.State()
        state.glossary = Glossary(
            global: [GlossaryEntry(term: "Claude", variants: ["クロード"]), GlossaryEntry(term: "Solanthus", variants: ["ソランサス"])],
            tags: ["acme": [GlossaryEntry(term: "Claude Code", variants: ["クロードコード"])]]
        )
        state.customTags = ["acme"]
        state.loaded = true
        let store = TestStore(initialState: state) { GlossaryFeature() }
        await store.send(.queryChanged("くろーど")) { $0.query = "くろーど" }
        #expect(store.state.rows.isEmpty)
        await store.send(.queryChanged("クロード")) { $0.query = "クロード" }
        #expect(store.state.rows.map(\.entry.term) == ["Claude", "Claude Code"])
        await store.send(.queryChanged("claude code")) { $0.query = "claude code" }
        #expect(store.state.rows.map(\.entry.term) == ["Claude Code"])
        await store.send(.queryChanged("")) { $0.query = "" }
        await store.send(.filterChanged(.tag("acme"))) { $0.filter = .tag("acme") }
        #expect(store.state.rows.map(\.entry.term) == ["Claude Code"])
        // 絞っている範囲に語を足す
        await store.send(.addTapped) {
            $0.draft = GlossaryFeature.Draft(origin: .settings, scope: .tag("acme"), scopes: [.global, .tag("acme")])
        }
        await store.send(.draftCancelled) { $0.draft = nil }
        await store.send(.filterChanged(nil)) { $0.filter = nil }
        #expect(store.state.rows.count == 3)
    }

    @Test func 読めなければ知らせて直させない() async {
        let store = TestStore(initialState: GlossaryFeature.State()) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.glossary = { throw Broken() }
            $0.meeting.customTags = { [] }
        }
        await store.send(.task)
        await store.receive(\.loadFailed) { $0.loaded = true; $0.loadFailed = true; $0.banner = .glossaryLoadFailed }
        await store.receive(\.tagsLoaded)
        await store.send(.addTapped)
        await store.send(.editTapped("Claude", .global))
        await store.send(.deleteTapped("Claude", .global))
        await store.send(.scopeChangeTapped("Claude", from: .global, to: .tag("a")))
        await store.send(.bannerDismissed) { $0.banner = nil }
    }

    @Test func 足す直す() async {
        let calls = LockIsolated<[String]>([])
        var state = GlossaryFeature.State()
        state.glossary = base
        state.loaded = true
        state.customTags = ["定例"]
        let after = Glossary(global: [GlossaryEntry(term: "Claude", variants: ["クロード", "くろーど"])])
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.upsertGlossaryEntry = { entry, scope, previous in
                calls.withValue { $0.append("upsert \(entry.term) \(entry.variants) \(scope) \(previous ?? "-")") }
                return after
            }
        }
        await store.send(.addTapped) {
            $0.draft = GlossaryFeature.Draft(origin: .settings, scope: .global, scopes: [.global, .tag("定例"), .tag("古いタグ")])
        }
        // 表記が空なら保存しない
        await store.send(.draftSaveTapped)
        await store.send(.draftCancelled) { $0.draft = nil }

        await store.send(.editTapped("無い語", .global))
        await store.send(.editTapped("Claude", .tag("古いタグ")))
        // 直す欄では効く範囲を変えない（表の列で変える）
        await store.send(.editTapped("Claude", .global)) {
            $0.draft = GlossaryFeature.Draft(
                origin: .settings, scope: .global, scopes: [.global], previous: "Claude", term: "Claude", variants: "クロード"
            )
        }
        await store.send(.draftVariantsChanged("クロード、くろーど")) { $0.draft?.variants = "クロード、くろーど" }
        await store.send(.draftTermChanged(" Claude ")) { $0.draft?.term = " Claude " }
        await store.send(.draftScopeChanged(.tag("定例")))
        await store.send(.draftSaveTapped)
        await store.receive(\.saved) { $0.glossary = after; $0.draft = nil }
        #expect(calls.value == ["upsert Claude [\"クロード\", \"くろーど\"] global Claude"])
    }

    @Test func 消すと知らせを出し元に戻すと前の辞書に戻す() async {
        let calls = LockIsolated<[String]>([])
        var state = GlossaryFeature.State()
        state.glossary = base
        state.loaded = true
        state.draft = GlossaryFeature.Draft(origin: .settings, scope: .global, scopes: [.global], term: "書きかけ")
        let base = self.base
        let removed = Glossary(tags: ["古いタグ": [GlossaryEntry(term: "X")]])
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.removeGlossaryEntry = { term, scope in
                calls.withValue { $0.append("remove \(term) \(scope)") }
                return removed
            }
            $0.meeting.restoreGlossary = { previous in
                calls.withValue { $0.append("restore \(previous == base)") }
                return previous
            }
        }
        // 無い語は消さない
        await store.send(.deleteTapped("Claude", .tag("古いタグ")))
        await store.send(.deleteTapped("Claude", .global))
        // 書きかけの語は閉じない
        await store.receive(\.changed) {
            $0.glossary = removed
            $0.toastSerial = 1
            $0.toast = GlossaryFeature.Toast(id: 1, message: .removed("Claude"), previous: base)
        }
        // 古い知らせの id では何もしない
        await store.send(.undoTapped(0))
        await store.send(.undoTapped(1)) { $0.toast = nil }
        await store.receive(\.changed) {
            $0.glossary = base
            $0.toastSerial = 2
            $0.toast = GlossaryFeature.Toast(id: 2, message: .restored)
        }
        // 元に戻した知らせは、もう戻せない
        await store.send(.undoTapped(2))
        await store.send(.toastDismissed(1))
        await store.send(.toastDismissed(2)) { $0.toast = nil }
        #expect(calls.value == ["remove Claude global", "restore true"])
        #expect(store.state.draft?.term == "書きかけ")
    }

    @Test func 表の＋で誤りの形を1つ足して知らせ元に戻せる() async {
        let calls = LockIsolated<[String]>([])
        var state = GlossaryFeature.State()
        state.glossary = base
        state.loaded = true
        let base = self.base
        let added = base.upserting(GlossaryEntry(term: "Claude", variants: ["クロード", "くろーど"]), in: .global, replacing: "Claude")
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.upsertGlossaryEntry = { entry, scope, previous in
                calls.withValue { $0.append("upsert \(entry.term) \(entry.variants) \(scope) \(previous ?? "-")") }
                return added
            }
        }
        // 空・既にある形・正しい表記と同じ・無い語は足さない
        await store.send(.variantAddSubmitted(term: "Claude", scope: .global, text: "  "))
        await store.send(.variantAddSubmitted(term: "Claude", scope: .global, text: "クロード"))
        await store.send(.variantAddSubmitted(term: "Claude", scope: .global, text: "Claude"))
        await store.send(.variantAddSubmitted(term: "無い語", scope: .global, text: "x"))
        await store.send(.variantAddSubmitted(term: "Claude", scope: .global, text: " くろーど "))
        await store.receive(\.changed) {
            $0.glossary = added
            $0.toastSerial = 1
            $0.toast = GlossaryFeature.Toast(id: 1, message: .variantAdded("くろーど", "Claude"), previous: base)
        }
        #expect(calls.value == ["upsert Claude [\"クロード\", \"くろーど\"] global Claude"])
    }

    @Test func 揺れだけ違う正しい表記で足すと既存の語にまとまる() async {
        var state = GlossaryFeature.State()
        state.glossary = base
        state.loaded = true
        state.draft = GlossaryFeature.Draft(origin: .settings, scope: .global, scopes: [.global], term: "ｃｌａｕｄｅ", variants: "くろーど")
        let base = self.base
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.upsertGlossaryEntry = { entry, scope, previous in base.upserting(entry, in: scope, replacing: previous) }
        }
        await store.send(.draftSaveTapped)
        await store.receive(\.saved) {
            $0.glossary.global = [GlossaryEntry(term: "Claude", variants: ["クロード", "くろーど"])]
            $0.draft = nil
        }
    }

    @Test func 効く範囲を変えると語を移して知らせる() async {
        let calls = LockIsolated<[String]>([])
        var state = GlossaryFeature.State()
        state.glossary = base
        state.loaded = true
        state.customTags = ["定例"]
        let base = self.base
        let moved = base.moving("Claude", from: .global, to: .tag("定例"))
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.moveGlossaryEntry = { term, from, to in
                calls.withValue { $0.append("move \(term) \(from) \(to)") }
                return moved
            }
        }
        // 同じ範囲・選べない範囲・無い語は変えない
        await store.send(.scopeChangeTapped("Claude", from: .global, to: .global))
        await store.send(.scopeChangeTapped("Claude", from: .global, to: .tag("無いタグ")))
        await store.send(.scopeChangeTapped("無い語", from: .global, to: .tag("定例")))
        await store.send(.scopeChangeTapped("Claude", from: .global, to: .tag("定例")))
        await store.receive(\.changed) {
            $0.glossary = moved
            $0.toastSerial = 1
            $0.toast = GlossaryFeature.Toast(id: 1, message: .moved("Claude", .tag("定例")), previous: base)
        }
        #expect(calls.value == ["move Claude global tag(\"定例\")"])
        #expect(store.state.rows.map(\.id) == ["tag:定例|Claude", "tag:古いタグ|X"])
    }

    @Test func 書けなければ知らせて直している語を残す() async {
        var state = GlossaryFeature.State()
        state.loaded = true
        state.draft = GlossaryFeature.Draft(origin: .settings, scope: .global, scopes: [.global], term: "A")
        state.glossary = Glossary(global: [GlossaryEntry(term: "B")])
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.upsertGlossaryEntry = { _, _, _ in throw Broken() }
            $0.meeting.removeGlossaryEntry = { _, _ in throw Broken() }
        }
        await store.send(.draftSaveTapped)
        await store.receive(\.saveFailed) { $0.banner = .glossarySaveFailed }
        #expect(store.state.draft != nil)
        await store.send(.deleteTapped("B", .global))
        await store.receive(\.saveFailed)
        #expect(store.state.toast == nil)
    }
}

@MainActor
@Suite struct GlossaryFromTranscriptTests {
    @Test func 文字起こしから足すと会議のタグを選べ保存したら開いている会議を読み直す() async {
        let lines = LineNumbering.numbered([Utterance(id: UUID(0), speaker: .me, start: 0, end: 1, text: "クロードの話")])
        let before = MeetingDetailData(meetingID: "a", lines: lines, naming: .final)
        let afterLines = LineNumbering.numbered([Utterance(id: UUID(0), speaker: .me, start: 0, end: 1, text: "Claudeの話")])
        let after = MeetingDetailData(meetingID: "a", lines: afterLines, naming: .final)
        let saved = Glossary(tags: ["acme": [GlossaryEntry(term: "Claude", variants: ["クロード"])]])
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: before)]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.glossary = { Glossary() }
            $0.meeting.upsertGlossaryEntry = { _, _, _ in saved }
            $0.meeting.detail = { _ in after }
        }
        await store.send(.glossary(.addFromTranscript(variant: " クロード\n", tags: ["acme"]))) {
            $0.glossary.draft = GlossaryFeature.Draft(origin: .transcript, scope: .global, scopes: [.global, .tag("acme")], variants: "クロード")
        }
        await store.receive(\.glossary.loaded) { $0.glossary.loaded = true }
        await store.send(.glossary(.draftTermChanged("Claude"))) { $0.glossary.draft?.term = "Claude" }
        await store.send(.glossary(.draftScopeChanged(.tag("acme")))) { $0.glossary.draft?.scope = .tag("acme") }
        await store.send(.glossary(.draftSaveTapped))
        await store.receive(\.glossary.saved) { $0.glossary.glossary = saved; $0.glossary.draft = nil }
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"]?.data = after }

        // 辞書を読み終えていれば読み直さない。会議の画面を閉じていれば読み直さない
        await store.send(.roomClosed("a")) {
            $0.rooms = []
        }
        await store.send(.glossary(.addFromTranscript(variant: "x", tags: []))) {
            $0.glossary.draft = GlossaryFeature.Draft(origin: .transcript, scope: .global, scopes: [.global], variants: "x")
        }
        await store.send(.glossary(.draftTermChanged("X"))) { $0.glossary.draft?.term = "X" }
        await store.send(.glossary(.draftSaveTapped))
        await store.receive(\.glossary.saved) { $0.glossary.draft = nil }
    }
}

@MainActor
@Suite struct GlossarySuggestionFeatureTests {
    @Test func 候補を押すと正しい表記に入れて会議のタグの欄で開き辞書を読んでいなければ読む() async {
        let store = TestStore(initialState: GlossaryFeature.State()) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.glossary = { Glossary() }
        }
        await store.send(.loadIfNeeded)
        await store.receive(\.loaded) { $0.loaded = true }
        await store.send(.loadIfNeeded)
        await store.send(.suggestionTapped(term: "SoXAI", tags: ["acme"])) {
            $0.draft = GlossaryFeature.Draft(origin: .transcript, scope: .tag("acme"), scopes: [.global, .tag("acme")], term: "SoXAI")
        }
        await store.send(.draftCancelled) { $0.draft = nil }
        await store.send(.suggestionTapped(term: "OPL", tags: [])) {
            $0.draft = GlossaryFeature.Draft(origin: .transcript, scope: .global, scopes: [.global], term: "OPL")
        }
    }

    @Test func 辞書を読めていなければ候補を押したときに読み直す() async {
        var state = GlossaryFeature.State()
        state.loaded = true
        state.loadFailed = true
        let store = TestStore(initialState: state) {
            GlossaryFeature()
        } withDependencies: {
            $0.meeting.glossary = { Glossary() }
        }
        await store.send(.suggestionTapped(term: "OPL", tags: [])) {
            $0.draft = GlossaryFeature.Draft(origin: .transcript, scope: .global, scopes: [.global], term: "OPL")
        }
        await store.receive(\.loaded) { $0.loadFailed = false }
    }
}
