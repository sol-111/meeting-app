import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

/// 設定の窓（⌘,）の用語の辞書。1 枚の表（正しい表記・誤りの形・効く範囲・直す／消す）
public struct GlossarySettingsView: View {
    @Bindable var store: StoreOf<GlossaryFeature>

    public init(store: StoreOf<GlossaryFeature>) {
        self.store = store
    }

    private var addingDraft: GlossaryFeature.Draft? {
        store.draft.flatMap { $0.origin == .settings && $0.previous == nil ? $0 : nil }
    }

    /// 効く範囲で絞る欄は、タグの欄に語があるときだけ出す
    private var showsFilter: Bool { store.showsScopes && !store.glossary.tags.isEmpty }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let banner = store.banner {
                NoticeRow(text: banner.text, color: MeetingTheme.warning) {
                    Button(MeetingText.dismiss.text) { store.send(.bannerDismissed) }
                }
            }
            topBar
            Text(MeetingText.glossaryHint.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let draft = addingDraft {
                GlossaryEntryEditor(store: store, draft: draft)
            }
            table
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastBar(
                    id: toast.id,
                    text: GlossaryLabels.toast(toast.message),
                    undoLabel: toast.previous == nil ? nil : MeetingText.undo.text,
                    undo: toast.previous == nil ? nil : { store.send(.undoTapped(toast.id)) }
                ) { store.send(.toastDismissed(toast.id)) }
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast?.id)
        .task { await store.send(.task).finish() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(MeetingTheme.tertiary)
                TextField(MeetingText.glossarySearch.text, text: Binding(get: { store.query }, set: { store.send(.queryChanged($0)) }))
                    .textFieldStyle(.plain)
                if !store.query.isEmpty {
                    Button(MeetingText.searchClear.text, systemImage: "xmark.circle.fill") { store.send(.queryChanged("")) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(MeetingTheme.tertiary)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(width: 220, height: 32)
            .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
            if showsFilter {
                Picker(MeetingText.glossaryColumnScope.text, selection: Binding(get: { store.filter }, set: { store.send(.filterChanged($0)) })) {
                    Text(MeetingText.glossaryFilterAll.text).tag(GlossaryScope?.none)
                    ForEach(store.scopes, id: \.self) { scope in
                        Text(GlossaryLabels.scope(scope)).tag(GlossaryScope?.some(scope))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help(MeetingText.glossaryScopeHelp.text)
            }
            Spacer(minLength: 8)
            Button(MeetingText.glossaryAddPlus.text) { store.send(.addTapped) }
                .buttonStyle(BrandButtonStyle(height: 32))
                .disabled(!store.canEdit || addingDraft != nil)
                .help(MeetingText.glossaryAdd.text)
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            GlossaryRowLayout(showsScope: store.showsScopes) {
                Text(MeetingText.glossaryTerm.text)
                Text(MeetingText.glossaryColumnVariants.text)
                Text(MeetingText.glossaryColumnScope.text).help(MeetingText.glossaryScopeHelp.text)
                Text(verbatim: "")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(MeetingTheme.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(MeetingTheme.border).frame(height: 1) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.allRows.isEmpty {
                        emptyState
                    } else if store.rows.isEmpty {
                        Text(MeetingText.glossaryNoMatch.text)
                            .font(.system(size: 13))
                            .foregroundStyle(MeetingTheme.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                    ForEach(store.rows) { row in
                        if let draft = store.draft, draft.origin == .settings, draft.previous == row.entry.term, draft.scope == row.scope {
                            GlossaryEntryEditor(store: store, draft: draft).padding(.vertical, 6)
                        } else {
                            GlossaryTableRow(store: store, row: row)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 12)
        .background(MeetingTheme.raised.opacity(0.5), in: .rect(cornerRadius: MeetingTheme.radius))
        .overlay(RoundedRectangle(cornerRadius: MeetingTheme.radius).strokeBorder(MeetingTheme.border))
        .frame(maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "character.book.closed").font(.system(size: 24)).foregroundStyle(MeetingTheme.tertiary)
            Text(MeetingText.glossaryEmptyTitle.text).font(.system(size: 14, weight: .medium))
            Text(MeetingText.glossaryFooterHint.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(String(format: MeetingText.glossaryCount.text, store.query.isEmpty && store.filter == nil ? store.allRows.count : store.rows.count))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(MeetingTheme.secondary)
            if !store.allRows.isEmpty {
                Text(MeetingText.glossaryFooterHint.text)
                    .font(.system(size: 11))
                    .foregroundStyle(MeetingTheme.tertiary)
                    .lineLimit(2)
            }
        }
    }
}

/// 表の列の幅（正しい表記・誤りの形・効く範囲・道具）
struct GlossaryRowLayout<Content: View>: View {
    let showsScope: Bool
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { parts in
            HStack(alignment: .center, spacing: 12) {
                if parts.count > 0 { parts[0].frame(width: 150, alignment: .leading) }
                if parts.count > 1 { parts[1].frame(maxWidth: .infinity, alignment: .leading) }
                if showsScope, parts.count > 2 { parts[2].frame(width: 120, alignment: .leading) }
                if parts.count > 3 { parts[3].frame(width: 66, alignment: .trailing) }
            }
        }
    }
}

/// 表の 1 行
struct GlossaryTableRow: View {
    let store: StoreOf<GlossaryFeature>
    let row: GlossaryFeature.Row
    @State private var hovering = false
    @State private var addingVariant = false
    @State private var newVariant = ""
    @FocusState private var variantFocused: Bool

    var body: some View {
        GlossaryRowLayout(showsScope: store.showsScopes) {
            Text(row.entry.term)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MeetingTheme.text)
                .textSelection(.enabled)
                .lineLimit(2)
            FlowLayout(spacing: 4, lineSpacing: 4) {
                if row.entry.variants.isEmpty {
                    Text("—").foregroundStyle(MeetingTheme.tertiary)
                }
                ForEach(row.entry.variants, id: \.self) { variant in
                    Text(variant)
                        .font(.system(size: 12))
                        .foregroundStyle(MeetingTheme.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: MeetingTheme.badgeRadius))
                }
                variantAdder
            }
            scopeMenu
            HStack(spacing: 2) {
                Button(MeetingText.glossaryEdit.text, systemImage: "pencil") { store.send(.editTapped(row.entry.term, row.scope)) }
                    .buttonStyle(ToolButtonStyle())
                    .help(MeetingText.glossaryEdit.text)
                    .accessibilityLabel(String(format: MeetingText.glossaryEditLabel.text, row.entry.term))
                Button(MeetingText.glossaryDelete.text, systemImage: "trash") { store.send(.deleteTapped(row.entry.term, row.scope)) }
                    .buttonStyle(DangerButtonStyle(bordered: false, size: 28))
                    .help(MeetingText.glossaryDelete.text + "（元に戻せます）")
                    .accessibilityLabel(String(format: MeetingText.glossaryDeleteLabel.text, row.entry.term))
            }
            .opacity(hovering ? 1 : 0.55)
        }
        .disabled(!store.canEdit)
        .padding(.vertical, 8)
        .background(hovering ? MeetingTheme.hover : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(MeetingTheme.border.opacity(0.6)).frame(height: 1) }
        .onHover { hovering = $0 }
    }

    /// 誤りの形の札のあとの「＋」。押すとその場に欄を開き、Return で 1 つ足す（Esc でやめる）
    @ViewBuilder private var variantAdder: some View {
        if addingVariant {
            TextField(MeetingText.glossaryVariantPlaceholder.text, text: $newVariant)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.text)
                .padding(.horizontal, 7)
                .frame(width: 170, height: 22)
                .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: MeetingTheme.badgeRadius))
                .overlay(RoundedRectangle(cornerRadius: MeetingTheme.badgeRadius).strokeBorder(MeetingTheme.accent.opacity(0.7)))
                .focused($variantFocused)
                .onSubmit {
                    store.send(.variantAddSubmitted(term: row.entry.term, scope: row.scope, text: newVariant))
                    closeVariantAdder()
                }
                .onKeyPress(.escape) {
                    closeVariantAdder()
                    return .handled
                }
                .onChange(of: variantFocused) { _, focused in
                    if !focused, newVariant.trimmingCharacters(in: .whitespaces).isEmpty { closeVariantAdder() }
                }
                .onAppear { variantFocused = true }
                .accessibilityLabel(String(format: MeetingText.glossaryVariantAddLabel.text, row.entry.term))
        } else {
            Button(MeetingText.glossaryVariantAdd.text, systemImage: "plus") { addingVariant = true }
                .labelStyle(.iconOnly)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hovering ? MeetingTheme.accent : MeetingTheme.tertiary)
                .frame(width: 22, height: 20)
                .background(hovering ? MeetingTheme.raisedStrong : Color.clear, in: .rect(cornerRadius: MeetingTheme.badgeRadius))
                .contentShape(.rect)
                .buttonStyle(.plain)
                .help(MeetingText.glossaryVariantAdd.text)
                .accessibilityLabel(String(format: MeetingText.glossaryVariantAddLabel.text, row.entry.term))
        }
    }

    private func closeVariantAdder() {
        addingVariant = false
        newVariant = ""
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(store.scopes, id: \.self) { scope in
                Button {
                    store.send(.scopeChangeTapped(row.entry.term, from: row.scope, to: scope))
                } label: {
                    if scope == row.scope {
                        Label(GlossaryLabels.scope(scope), systemImage: "checkmark")
                    } else {
                        Text(GlossaryLabels.scope(scope))
                    }
                }
            }
        } label: {
            Text(GlossaryLabels.scopeShort(row.scope)).font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(MeetingText.glossaryScopeHelp.text)
        .accessibilityLabel(String(format: MeetingText.glossaryScopeLabel.text, row.entry.term))
    }
}

/// 語を足す・直す欄（設定の窓と、会議の画面のシート）
struct GlossaryEntryEditor: View {
    let store: StoreOf<GlossaryFeature>
    let draft: GlossaryFeature.Draft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if draft.scopes.count > 1 {
                Picker(MeetingText.glossaryScope.text, selection: Binding(get: { draft.scope }, set: { store.send(.draftScopeChanged($0)) })) {
                    ForEach(draft.scopes, id: \.self) { scope in
                        Text(GlossaryLabels.scope(scope)).tag(scope)
                    }
                }
            }
            GlossaryTermField(
                placeholder: MeetingText.glossaryTerm.text,
                text: draft.term,
                onChange: { store.send(.draftTermChanged($0)) },
                entries: store.glossary.entries(in: draft.scope),
                variants: Glossary.parseVariants(draft.variants),
                previous: draft.previous
            )
            TextField(MeetingText.glossaryVariants.text, text: Binding(get: { draft.variants }, set: { store.send(.draftVariantsChanged($0)) }), axis: .vertical)
            HStack {
                Spacer()
                Button(MeetingText.cancel.text) { store.send(.draftCancelled) }
                Button(MeetingText.glossarySave.text) { store.send(.draftSaveTapped) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.entry == nil || !store.canEdit)
            }
        }
        .padding(8)
        .background(MeetingTheme.accent.opacity(0.08), in: .rect(cornerRadius: MeetingTheme.radius))
    }
}

/// 会議の画面から開く「辞書に足す」のシート
struct GlossaryAddSheet: View {
    let store: StoreOf<GlossaryFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(MeetingText.glossaryAddFromTranscript.text).font(.headline)
            if let banner = store.banner {
                Text(banner.text).font(.callout).foregroundStyle(MeetingTheme.warning)
            }
            if let draft = store.draft {
                GlossaryEntryEditor(store: store, draft: draft)
            }
        }
        .padding(16)
        .frame(minWidth: 380)
    }
}

enum GlossaryLabels {
    static func scope(_ scope: GlossaryScope) -> String {
        switch scope {
        case .global: MeetingText.glossaryGlobal.text
        case let .tag(name): name
        }
    }

    /// 表の列の字（タグは # を付ける）
    static func scopeShort(_ scope: GlossaryScope) -> String {
        switch scope {
        case .global: MeetingText.glossaryGlobal.text
        case let .tag(name): "# \(name)"
        }
    }

    static func toast(_ message: GlossaryFeature.Toast.Message) -> String {
        switch message {
        case let .removed(term): String(format: MeetingText.toastGlossaryRemoved.text, term)
        case let .moved(term, target): String(format: MeetingText.toastGlossaryMoved.text, term, Self.scope(target))
        case let .variantAdded(variant, term): String(format: MeetingText.toastGlossaryVariantAdded.text, term, variant)
        case .restored: MeetingText.toastGlossaryRestored.text
        }
    }
}

/// 文字起こしで選んでいる文（選ぶ欄が `NSTextView` のときだけ取れる。取れなければ nil）
@MainActor
enum TranscriptSelection {
    static func current() -> String? {
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView else { return nil }
        let range = view.selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (view.string as NSString).length else { return nil }
        let text = (view.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// 会議の画面の文字起こしから用語の辞書に足す欄
struct GlossaryDraftSheet: ViewModifier {
    @Bindable var store: StoreOf<MeetingFeature>

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { store.glossary.draft?.origin == .transcript },
            set: { if !$0 { store.send(.glossary(.draftCancelled)) } }
        )) {
            GlossaryAddSheet(store: store.scope(state: \.glossary, action: \.glossary))
        }
    }
}
