import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

/// 誤りの候補の窓（左が文字起こしの表記、右が直せる正しい表記。チェックした語を辞書に取り込む）
struct GlossaryCandidatesSheet: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Text(MeetingText.candidatesHint.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let note = store.candidates?.note {
                CandidatesNote(text: MeetingMessages.text(note))
            }
            content
            footer
        }
        .padding(MeetingTheme.spacingLarge)
        .frame(width: 660)
        .background(MeetingTheme.background)
        .background(WindowSharingNone())
        // 右の欄で辞書の中の語を出すため、まだ読んでいなければ読む
        .task { store.send(.glossary(.loadIfNeeded)) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(MeetingText.candidates.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MeetingTheme.text)
            GuideButton(.glossary)
            Spacer()
            if store.candidates?.phase == .ready {
                Button(MeetingText.candidatesRerun.text, systemImage: "arrow.clockwise") { store.send(.candidates(.rerunTapped)) }
                    .buttonStyle(GhostButtonStyle())
                    .help(MeetingText.candidatesHelp.text)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let sheet = store.candidates {
            switch sheet.phase {
            case .checking:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            case .searching:
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(MeetingText.candidatesLoading.text)
                        .font(.system(size: 13))
                        .foregroundStyle(MeetingTheme.textMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            case .ready, .importing:
                if sheet.rows.isEmpty {
                    if sheet.note == nil {
                        Text(MeetingText.candidatesEmpty.text)
                            .font(.system(size: 13))
                            .foregroundStyle(MeetingTheme.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                } else {
                    CandidatesList(store: store, sheet: sheet)
                        .disabled(sheet.phase == .importing)
                }
            }
        }
    }

    private var footer: some View {
        let count = store.candidates?.picks.count ?? 0
        let ready = store.candidates?.phase == .ready
        return HStack(spacing: 10) {
            Spacer()
            if store.candidates?.phase == .importing { ProgressView().controlSize(.small) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.candidates(.cancelled)) }
                .buttonStyle(GhostButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(String(format: MeetingText.candidatesImport.text, count)) { store.send(.candidates(.importTapped)) }
                .buttonStyle(BrandButtonStyle(height: 32))
                .keyboardShortcut(.defaultAction)
                .disabled(!ready || count == 0)
        }
    }
}

private struct CandidatesNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5))
        .foregroundStyle(MeetingTheme.warning)
        .padding(10)
        .background(MeetingTheme.warning.opacity(0.10), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.warning.opacity(0.35)))
    }
}

private struct CandidatesList: View {
    let store: StoreOf<MeetingFeature>
    let sheet: MeetingFeature.CandidatesSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(MeetingText.candidatesScope.text)
                    .font(.system(size: 12))
                    .foregroundStyle(MeetingTheme.secondary)
                Picker(MeetingText.candidatesScope.text, selection: Binding(get: { sheet.scope }, set: { store.send(.candidates(.scopeChanged($0))) })) {
                    ForEach(sheet.scopes, id: \.self) { scope in
                        Text(Self.label(scope)).tag(scope)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sheet.rows) { row in
                        CandidateRowView(store: store, row: row)
                        if row.id != sheet.rows.last?.id { Divider().overlay(MeetingTheme.border) }
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .background(MeetingTheme.panel, in: .rect(cornerRadius: MeetingTheme.radius))
            .overlay(RoundedRectangle(cornerRadius: MeetingTheme.radius).strokeBorder(MeetingTheme.border))
        }
    }

    static func label(_ scope: GlossaryScope) -> String {
        switch scope {
        case .global: MeetingText.glossaryGlobal.text
        case let .tag(name): "# \(name)"
        }
    }
}

private struct CandidateRowView: View {
    let store: StoreOf<MeetingFeature>
    let row: MeetingFeature.CandidateRow

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Toggle(isOn: Binding(get: { row.checked }, set: { store.send(.candidates(.toggled(row.wrong, $0))) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("\(MeetingText.candidatesInclude.text)（\(row.wrong)）")
            Button {
                store.send(.candidates(.lineTapped(row.wrong)))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.wrong)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(MeetingTheme.text)
                        .lineLimit(1)
                    if !row.context.isEmpty {
                        Text(row.line.map { "#\($0)  " + row.context } ?? row.context)
                            .font(.system(size: 11.5))
                            .foregroundStyle(MeetingTheme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(row.line == nil)
            .help(MeetingText.candidatesOpenLine.text)
            Image(systemName: "arrow.right")
                .font(.system(size: 11))
                .foregroundStyle(MeetingTheme.tertiary)
            GlossaryTermField(
                placeholder: MeetingText.candidatesCorrect.text,
                text: row.draft,
                onChange: { store.send(.candidates(.edited(row.wrong, $0))) },
                entries: store.glossary.glossary.entries(in: store.candidates?.scope ?? .global),
                variants: [row.wrong],
                style: .compact
            )
            .frame(width: 210)
            Button(MeetingText.candidatesIgnore.text) { store.send(.candidates(.ignoreTapped(row.wrong))) }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .help(MeetingText.candidatesIgnore.text)
                .accessibilityLabel("\(MeetingText.candidatesIgnore.text)（\(row.wrong)）")
        }
        .padding(.vertical, 8)
        .opacity(row.checked ? 1 : 0.55)
    }
}
