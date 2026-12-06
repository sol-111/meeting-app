import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

struct MeetingSearchResults: View {
    let store: StoreOf<MeetingFeature>

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if store.search.results.isEmpty, !store.search.searching {
                    Text(MeetingText.searchEmpty.text).foregroundStyle(MeetingTheme.secondary).padding(.horizontal, 14)
                }
                ForEach(store.search.results) { hit in
                    SearchHitRow(store: store, hit: hit)
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }
}

private struct SearchHitRow: View {
    let store: StoreOf<MeetingFeature>
    let hit: MeetingSearchHit
    @State private var hovering = false

    private var title: String {
        if let title = hit.title, !title.isEmpty { return title }
        return MeetingDisplay.title(hit.meetingID, meetings: store.meetings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                store.send(.search(.resultTapped(hit.meetingID, line: hit.snippets.first?.line)))
            } label: {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MeetingTheme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(MeetingText.detailOpen.text)
            ForEach(hit.snippets, id: \.self) { snippet in
                Button {
                    store.send(.search(.resultTapped(hit.meetingID, line: snippet.line)))
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let line = snippet.line {
                            Text("#\(line)").font(.system(size: 12).monospacedDigit()).foregroundStyle(MeetingTheme.accent)
                        }
                        Text(snippet.text)
                            .font(.system(size: 13))
                            .foregroundStyle(MeetingTheme.secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(hit.meetingID == store.recordingID)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(hovering ? MeetingTheme.hover : Color.clear, in: .rect(cornerRadius: 10))
        .onHover { hovering = $0 }
    }
}

/// 質問の欄（会議の画面の右）。文字起こしだけを Claude に渡して答えさせる。続けて聞け、根拠を押すとその行を光らせる
struct ChatPanelView: View {
    let store: StoreOf<MeetingFeature>
    /// 会議の id
    let scope: String
    let panel: MeetingFeature.ChatPanel
    @FocusState private var inputFocused: Bool

    private var duringRecording: Bool { scope == store.recordingID }

    /// 根拠を、今の画面の行の番号に直す
    private var currentLine: ((ChatRef) -> Int?)? {
        if duringRecording {
            let lines = store.liveLines
            return { $0.line(in: lines, basis: .liveArrival) }
        }
        guard let data = store.rooms[id: scope]?.data else { return nil }
        return { $0.line(in: data.lines, basis: data.chatBasis) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if panel.turns.isEmpty && panel.pending == nil {
                            emptyState
                        }
                        ForEach(panel.turns) { turn in
                            ChatTurnRow(turn: turn, line: currentLine, open: { store.send(.chat(.refTapped(scope, $0))) }, copy: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(turn.answer, forType: .string)
                                store.send(.toast(.shown(.copiedAnswer, .room(scope))))
                            })
                            .id(turn.id)
                        }
                        if let pending = panel.pending {
                            VStack(alignment: .leading, spacing: 10) {
                                QuestionBubble(text: pending.text)
                                HStack(spacing: 6) {
                                    AskMark(size: 16, thinking: true)
                                    Text(MeetingText.chatRunning.text).font(.system(size: 12)).foregroundStyle(MeetingTheme.secondary)
                                }
                            }
                            .id("pending")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)
                .onChange(of: panel.turns.count) { _, _ in
                    guard let last = panel.turns.last else { return }
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .frame(maxHeight: .infinity)
            if let note = panel.note {
                Text(MeetingMessages.text(note)).font(.system(size: 12)).foregroundStyle(MeetingTheme.warning)
            }
            presets
            input
            Text(duringRecording ? MeetingMessages.text(.liveChatNotice) : MeetingText.chatEmpty.text)
                .font(.system(size: 11))
                .foregroundStyle(MeetingTheme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: scope) { store.send(.chat(.appeared(scope))) }
        .confirmationDialog(
            MeetingText.chatClearConfirm.text,
            isPresented: Binding(get: { panel.confirmClear }, set: { if !$0 { store.send(.chat(.clearCancelled(scope))) } }),
            titleVisibility: .visible
        ) {
            Button(MeetingText.chatClear.text, role: .destructive) { store.send(.chat(.clearConfirmed(scope))) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.chat(.clearCancelled(scope))) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(MeetingText.chatHeader.text).font(.system(size: 15, weight: .semibold))
            Text(duringRecording ? MeetingText.askSubtitleLive.text : MeetingText.askSubtitle.text)
                .font(.system(size: 12))
                .foregroundStyle(MeetingTheme.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !panel.turns.isEmpty {
                Button(MeetingText.chatClear.text, systemImage: "trash") { store.send(.chat(.clearTapped(scope))) }
                    .buttonStyle(DangerButtonStyle(bordered: false, size: 28))
                    .help(MeetingText.chatClear.text)
                    .disabled(panel.pending != nil)
            }
            Button(MeetingText.askCollapse.text, systemImage: "chevron.right") { store.send(.askCollapseToggled) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(MeetingTheme.secondary)
                .help(MeetingText.askCollapse.text)
        }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 8) {
            Text("✦").font(.system(size: 22)).brandGradientText().accessibilityHidden(true)
            Text(duringRecording ? MeetingText.askLiveEmpty.text : MeetingText.askSubtitle.text)
                .font(.system(size: 13))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .foregroundStyle(MeetingTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    private var input: some View {
        HStack(spacing: 8) {
            TextField(duringRecording ? MeetingText.askLivePlaceholder.text : MeetingText.chatPlaceholder.text, text: Binding(
                get: { panel.input }, set: { store.send(.chat(.inputChanged(scope, $0))) }
            ), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .lineLimit(1...4)
            .focused($inputFocused)
            .onSubmit { store.send(.chat(.sendTapped(scope))) }
            Button {
                store.send(.chat(.sendTapped(scope)))
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(MeetingTheme.onAccent)
                    .frame(width: 32, height: 32)
                    .background(MeetingTheme.brandGradient, in: .rect(cornerRadius: 8))
                    .opacity(panel.canSend ? 1 : 0.35)
            }
            .buttonStyle(.plain)
            .disabled(!panel.canSend)
            .help(MeetingText.chatSend.text)
            .accessibilityLabel(MeetingText.chatSend.text)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(MeetingTheme.raised, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(inputFocused ? MeetingTheme.accent : MeetingTheme.borderStrong))
        .background {
            // ⌘L で質問の欄へ
            Button(MeetingText.chatFocus.text) { inputFocused = true }
                .keyboardShortcut("l", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

extension ChatPanelView {
    private var presetContext: ChatPreset.Context { duringRecording ? .live : .meeting }

    private var presets: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(ChatPreset.presets(for: presetContext), id: \.self) { preset in
                    Button(MeetingMessages.chatPreset(preset).text) { store.send(.chat(.presetTapped(scope, preset))) }
                        .buttonStyle(ChipButtonStyle())
                        .disabled(panel.pending != nil || (duringRecording && store.utterances.isEmpty))
                }
            }
        }
        .scrollIndicators(.never)
    }
}

/// 自分の問い（右寄せの吹き出し）
struct QuestionBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(MeetingTheme.text)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MeetingTheme.userBubble, in: .rect(cornerRadius: 12))
        }
    }
}

/// 問いと答えの 1 回
struct ChatTurnRow: View {
    let turn: ChatTurn
    /// 今の画面の行の番号（会議 1 件への質問）。nil を返す根拠は、文字起こしが変わって開けない
    let line: ((ChatRef) -> Int?)?
    let open: (ChatRef) -> Void
    var copy: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            QuestionBubble(text: turn.question)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text("✦").accessibilityHidden(true)
                    Text("Claude")
                }
                .font(.system(size: 12, weight: .semibold))
                .brandGradientText()
                Text(turn.answer)
                    .font(.system(size: 13))
                    .lineSpacing(5)
                    .foregroundStyle(MeetingTheme.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if !turn.refs.isEmpty {
                        Text(MeetingText.chatRefs.text).font(.system(size: 12)).foregroundStyle(MeetingTheme.secondary)
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(turn.refs, id: \.self) { ref in
                                    let stale = line.map { $0(ref) == nil && ref.line != nil } ?? false
                                    RefChip(label(ref)) { open(ref) }
                                        .disabled(stale)
                                        .opacity(stale ? 0.4 : 1)
                                        .help(stale ? MeetingText.chatRefStale.text : "")
                                }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                    Spacer(minLength: 4)
                    if let copy {
                        Button(action: copy) {
                            Label(MeetingText.chatCopyAnswer.text, systemImage: "doc.on.doc")
                                .font(.system(size: 12))
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(MeetingTheme.secondary)
                        .help(MeetingText.chatCopyAnswerHelp.text)
                        .accessibilityLabel(MeetingText.chatCopyAnswerHelp.text)
                    }
                }
            }
        }
    }

    private func label(_ ref: ChatRef) -> String {
        let number = line.map { $0(ref) ?? ref.line } ?? ref.line
        return number.map { "#\($0)" } ?? ""
    }
}
