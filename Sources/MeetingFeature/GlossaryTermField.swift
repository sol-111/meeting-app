import DesignSystem
import MeetingDomain
import SwiftUI

/// 正しい表記の欄。打つと辞書の中の近い語が下に出て、選ぶとその語に足す（選ばずに保存すれば新しい語）。
/// 欄の下に、保存するとどうなるか（既存の語に足す／新しい語）を一言で出す
struct GlossaryTermField: View {
    enum Style {
        /// 設定の窓と「辞書に足す」の欄（説明は文で）
        case full
        /// 誤りの候補の行（狭い欄。説明は短く）
        case compact
    }

    let placeholder: String
    let text: String
    let onChange: (String) -> Void
    /// 比べる語（保存する欄の語）
    let entries: [GlossaryEntry]
    /// 足す誤りの形（説明の数に使う）
    var variants: [String] = []
    /// 直している語の前の表記（新しい語なら nil）
    var previous: String?
    var style: Style = .full

    @FocusState private var focused: Bool
    @State private var highlighted: Int?
    @State private var dismissed = false

    private var suggestions: [GlossaryTermSuggestion] {
        let found = GlossaryTermMatch.suggestions(for: text, in: entries.filter { $0.term != previous })
        // 選び終えた（打った字がそのまま辞書の表記）なら出さない
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return found.contains { $0.term == typed } ? [] : found
    }

    private var showsList: Bool { focused && !dismissed && !suggestions.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            field
            if showsList { list }
            if let hint { hintText(hint) }
        }
    }

    @ViewBuilder private var field: some View {
        let binding = Binding(get: { text }, set: { value in
            dismissed = false
            highlighted = nil
            onChange(value)
        })
        let base = TextField(placeholder, text: binding)
            .focused($focused)
            .onKeyPress(.downArrow) { move(by: 1) }
            .onKeyPress(.upArrow) { move(by: -1) }
            .onKeyPress(.return) { chooseHighlighted() }
            .onKeyPress(.escape) {
                guard showsList else { return .ignored }
                dismissed = true
                highlighted = nil
                return .handled
            }
            .accessibilityHint(suggestions.isEmpty ? "" : MeetingText.glossaryTermSuggestionHelp.text)
        switch style {
        case .full:
            base
        case .compact:
            base
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(MeetingTheme.text)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MeetingTheme.borderStrong))
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.term) { index, suggestion in
                Button {
                    select(suggestion)
                } label: {
                    HStack(spacing: 8) {
                        Text(suggestion.term)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MeetingTheme.text)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(String(format: MeetingText.glossaryTermVariantCount.text, suggestion.variantCount))
                            .font(.system(size: 11))
                            .foregroundStyle(MeetingTheme.tertiary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(index == highlighted ? MeetingTheme.accent.opacity(0.18) : Color.clear, in: .rect(cornerRadius: 5))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { if $0 { highlighted = index } }
                .accessibilityAddTraits(index == highlighted ? .isSelected : [])
            }
        }
        .padding(4)
        .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
        .help(MeetingText.glossaryTermSuggestionHelp.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingText.glossaryTermSuggestions.text)
    }

    private var outcome: GlossarySaveOutcome? {
        GlossaryTermMatch.outcome(term: text, variants: variants, in: entries, editing: previous)
    }

    private var hint: (text: String, merges: Bool)? {
        switch (outcome, style) {
        case (nil, _):
            nil
        case let (.merge(term, before, after), .full):
            (String(format: MeetingText.glossaryTermMerge.text, term, before, after), true)
        case let (.merge(term, _, _), .compact):
            (String(format: MeetingText.glossaryTermMergeShort.text, term), true)
        case (.new, .full):
            // 直している語の表記を変えないときは言うことが無い
            previous == nil ? (MeetingText.glossaryTermNew.text, false) : nil
        case (.new, .compact):
            (MeetingText.glossaryTermNewShort.text, false)
        }
    }

    private func hintText(_ hint: (text: String, merges: Bool)) -> some View {
        Label {
            Text(hint.text).lineLimit(style == .compact ? 1 : 2).truncationMode(.middle)
        } icon: {
            Image(systemName: hint.merges ? "arrow.triangle.merge" : "plus.circle")
        }
        .font(.system(size: 11))
        .foregroundStyle(hint.merges ? MeetingTheme.accent : MeetingTheme.tertiary)
    }

    private func move(by step: Int) -> KeyPress.Result {
        guard !TextComposition.active else { return .ignored }
        let count = suggestions.count
        guard count > 0, focused else { return .ignored }
        dismissed = false
        highlighted = highlighted.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)
        return .handled
    }

    private func chooseHighlighted() -> KeyPress.Result {
        // 日本語の変換を確定する Return は欄に任せる
        guard !TextComposition.active, showsList, let index = highlighted, suggestions.indices.contains(index) else { return .ignored }
        select(suggestions[index])
        return .handled
    }

    private func select(_ suggestion: GlossaryTermSuggestion) {
        onChange(suggestion.term)
        dismissed = true
        highlighted = nil
    }
}
