import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI
import TranscriptDomain

/// 会議の後の窓。上に会議名と操作、下に文字起こし（主）と Ask
struct MeetingDetailView: View {
    @Bindable var store: StoreOf<MeetingFeature>
    let room: MeetingFeature.Room
    let data: MeetingDetailData

    private var summary: MeetingSummary? { store.meetings.first { $0.id == room.id } }

    private var canFindCandidates: Bool {
        summary.map { MeetingDisplay.canFindCandidates($0, progress: store.finalize[$0.id], recordingID: store.recordingID) } ?? false
    }

    private var canName: Bool {
        summary.map { MeetingDisplay.canName($0, progress: store.finalize[$0.id], recordingID: store.recordingID) } ?? false
    }

    private var meta: String {
        guard let summary else { return "" }
        let speakers = TranscriptEditDisplay.speakers(data.lines).count
        return MeetingDisplay.roomMeta(summary.meta, speakers: speakers)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoomHeader(store: store, id: room.id, meta: meta, tags: summary?.meta.setup.tags ?? []) { headerActions }
            HStack(spacing: 0) {
                NumberedTranscript(
                    room: room,
                    data: data,
                    addToGlossary: { text in store.send(.glossary(.addFromTranscript(variant: text, tags: summary?.meta.setup.tags ?? []))) },
                    translation: TranscriptTranslationActions(
                        toggle: { store.send(.translation(.detailToggled(room.id, $0))) },
                        install: { store.send(.translation(.installTapped(data.language, .room(room.id)))) },
                        installing: store.translation.installing != nil
                    ),
                    edits: canName ? TranscriptEditActions.room(store, room.id) : nil,
                    copied: { number in store.send(.toast(.shown(.copiedLine(number), .room(room.id)))) },
                    automaticSelf: canName ? summary?.meta.automaticSelf : nil,
                    notSelf: { store.send(.notSelfTapped(room.id)) }
                )
                .id(room.id)
                .frame(minWidth: 320, maxWidth: .infinity)
                AskColumn(store: store) {
                    ChatPanelView(store: store, scope: room.id, panel: room.chat)
                }
            }
        }
        .modifier(GlossaryDraftSheet(store: store))
        .sheet(isPresented: Binding(get: { store.naming?.meetingID == room.id }, set: { if !$0 { store.send(.namingCancelled) } })) {
            SpeakerNamingSheet(store: store)
        }
        .sheet(isPresented: Binding(
            get: { store.candidates?.origin == .room && store.candidates?.meetingID == room.id },
            set: { if !$0 { store.send(.candidates(.cancelled)) } }
        )) {
            GlossaryCandidatesSheet(store: store)
        }
    }

    /// 上の操作。よく使う物は枠付き、たまに使う物は記号だけ、消すのは赤で線の右に離す
    @ViewBuilder private var headerActions: some View {
        if canFindCandidates {
            Button {
                store.send(.candidates(.opened(room.id, origin: .room)))
            } label: {
                HStack(spacing: 7) {
                    Text("✦").fontWeight(.bold).brandGradientText().accessibilityHidden(true)
                    Text(MeetingText.candidates.text)
                }
            }
            .buttonStyle(GhostButtonStyle())
            .help(MeetingText.candidatesHelp.text)
        }
        if canName {
            Button(MeetingText.naming.text, systemImage: "person.text.rectangle") { store.send(.namingTapped(room.id)) }
                .buttonStyle(GhostButtonStyle())
                .help(MeetingText.naming.text)
        }
        OnOffSegment(
            MeetingText.roomTranslate.text, off: MeetingText.toggleOff.text, on: MeetingText.toggleOn.text,
            isOn: Binding(get: { room.showsTranslation }, set: { store.send(.translation(.detailToggled(room.id, $0))) })
        )
        .help(MeetingText.translateToggle.text)
        Button(MeetingText.copyTranscript.text, systemImage: "doc.on.doc") {
            let text = MeetingDisplay.plainTranscript(data.lines) { data.names.name(for: $0, data.naming) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            store.send(.toast(.shown(.copiedTranscript, .room(room.id))))
        }
        .buttonStyle(GhostIconButtonStyle())
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .disabled(data.lines.isEmpty)
        .help(MeetingText.copyTranscriptHelp.text)
        .accessibilityLabel(MeetingText.copyTranscript.text)
        Rectangle().fill(MeetingTheme.separator).frame(width: 1, height: 22).padding(.horizontal, 4).accessibilityHidden(true)
        Button(MeetingText.delete.text, systemImage: "trash") { store.send(.deleteTapped(room.id)) }
            .buttonStyle(DangerButtonStyle())
            .disabled(room.id == store.recordingID)
            .help(MeetingText.deleteHelp.text)
            .accessibilityLabel(MeetingText.deleteRoomLabel.text)
    }
}

enum TextComposition {
    @MainActor static var active: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }
}

struct TranscriptTranslationActions {
    var toggle: (Bool) -> Void
    var install: () -> Void
    var installing: Bool
}

struct TranscriptEditActions {
    var send: (MeetingFeature.TranscriptEditAction) -> Void

    @MainActor static func room(_ store: StoreOf<MeetingFeature>, _ id: String) -> TranscriptEditActions {
        TranscriptEditActions { store.send(.room(id, .transcript($0))) }
    }
}

struct NumberedTranscript: View {
    let room: MeetingFeature.Room
    let data: MeetingDetailData
    let addToGlossary: (String) -> Void
    let translation: TranscriptTranslationActions
    var edits: TranscriptEditActions?
    var copied: (Int) -> Void = { _ in }
    /// 声で自動に「自分」と付けた話者（札に「自動」と「自分ではない」を出す）
    var automaticSelf: SpeakerLabel?
    var notSelf: () -> Void = {}
    @State private var query = ""
    @State private var speaker: SpeakerLabel?
    /// 今の当たり（`hits` の何番目か）
    @State private var hitIndex: Int?
    @FocusState private var searchFocused: Bool

    private var visible: [NumberedLine] { TranscriptLayout.filtered(data.lines, speaker: speaker) }
    private var groups: [TranscriptLayout.Group] { TranscriptLayout.groups(visible) }
    private var hits: [Int] { TranscriptLayout.hits(visible, query: query) }
    private var currentHit: Int? { hitIndex.flatMap { $0 < hits.count ? hits[$0] : nil } }
    private var shares: [TranscriptLayout.SpeakerShare] { TranscriptLayout.shares(data.lines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            if data.unanchoredEdits > 0 {
                Text(String(format: MeetingText.editsUnanchored.text, data.unanchoredEdits))
                    .font(.system(size: 12))
                    .foregroundStyle(MeetingTheme.warning)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if room.showsTranslation, let readiness = room.translation.unavailable, let note = MeetingMessages.translationReadiness(readiness) {
                            TranslationInstallRow(note: note, canInstall: readiness == .needsDownload, installing: translation.installing, install: translation.install)
                        }
                        if data.lines.isEmpty {
                            Text(MeetingText.transcriptEmpty.text).foregroundStyle(MeetingTheme.secondary).padding(12)
                        }
                        ForEach(groups) { group in
                            TranscriptGroupView(
                                group: group, data: data, room: room, hits: Set(hits), currentHit: currentHit,
                                edits: edits, addToGlossary: addToGlossary, copied: copied
                            )
                            .id(group.id)
                        }
                    }
                    .frame(maxWidth: 780, alignment: .leading)
                    .padding(.bottom, 32)
                }
                .scrollContentBackground(.hidden)
                .onChange(of: room.highlighted) { _, lines in
                    guard let first = lines.first else { return }
                    query = ""
                    speaker = nil
                    withAnimation { proxy.scrollTo(TranscriptLayout.groupID(of: first, in: TranscriptLayout.groups(data.lines)) ?? first, anchor: .center) }
                }
                .onChange(of: currentHit) { _, line in
                    guard let line, let id = TranscriptLayout.groupID(of: line, in: groups) else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    guard let first = room.highlighted.first else { return }
                    proxy.scrollTo(TranscriptLayout.groupID(of: first, in: groups) ?? first, anchor: .center)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 18)
        .onChange(of: query) { _, _ in hitIndex = hits.isEmpty ? nil : 0 }
        .onChange(of: speaker) { _, _ in hitIndex = hits.isEmpty ? nil : 0 }
        .sheet(isPresented: Binding(get: { edits != nil && room.merge != nil }, set: { if !$0 { edits?.send(.mergeCancelled) } })) {
            if let edits, let merge = room.merge {
                SpeakerMergeSheet(draft: merge, speakers: TranscriptEditDisplay.speakers(data.lines), names: data.names, naming: data.naming, edits: edits)
            }
        }
    }

    // MARK: - 話者の札と検索

    private var toolbar: some View {
        HStack(alignment: .center, spacing: 8) {
            if room.translation.running { ProgressView().controlSize(.small).help(MeetingText.translationRunning.text) }
            if shares.count > 1 {
                ForEach(shares, id: \.speaker) { share in
                    speakerChip(share)
                    if share.speaker == automaticSelf {
                        Button(MeetingText.voiceNotSelf.text, systemImage: "person.crop.circle.badge.xmark") { notSelf() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(ToolButtonStyle())
                            .help(MeetingText.voiceNotSelfHelp.text)
                            .accessibilityLabel(MeetingText.voiceNotSelf.text)
                    }
                }
                if let speaker, let share = shares.first(where: { $0.speaker == speaker }) {
                    Text(String(format: MeetingText.speakerFilterActive.text, data.names.name(for: speaker, data.naming), share.lines))
                        .font(.system(size: 12))
                        .foregroundStyle(MeetingTheme.accent)
                        .lineLimit(1)
                    Button(MeetingText.speakerFilterClear.text) { self.speaker = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(MeetingTheme.secondary)
                } else {
                    Text(MeetingText.speakerFilterHint.text)
                        .font(.system(size: 12))
                        .foregroundStyle(MeetingTheme.tertiary)
                        .lineLimit(1)
                }
                if let edits {
                    Button(MeetingText.speakerMerge.text, systemImage: "person.2") { edits.send(.mergeTapped) }
                        .buttonStyle(ToolButtonStyle())
                        .help(MeetingText.speakerMerge.text)
                }
            }
            Spacer(minLength: 8)
            searchField
        }
    }

    private func speakerChip(_ share: TranscriptLayout.SpeakerShare) -> some View {
        let name = data.names.name(for: share.speaker, data.naming)
        let selected = speaker == share.speaker
        return Button {
            speaker = selected ? nil : share.speaker
        } label: {
            HStack(spacing: 7) {
                Circle().fill(SpeakerStyle.color(share.speaker)).frame(width: 10, height: 10)
                Text(name).lineLimit(1)
                if share.speaker == automaticSelf {
                    Text(MeetingText.voiceAutomatic.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MeetingTheme.accent)
                        .padding(.horizontal, 5)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MeetingTheme.accent.opacity(0.6)))
                        .help(MeetingText.voiceAutomaticHelp.text)
                }
                Text("\(share.percent)%").foregroundStyle(selected ? MeetingTheme.text : MeetingTheme.tertiary).monospacedDigit()
            }
            .font(.system(size: 12))
            .foregroundStyle(selected ? MeetingTheme.text : MeetingTheme.body)
            .padding(.leading, 8)
            .padding(.trailing, 11)
            .frame(height: 30)
            .background(selected ? MeetingTheme.accent.opacity(0.14) : Color.clear, in: .capsule)
            .overlay(Capsule().strokeBorder(selected ? MeetingTheme.accent : MeetingTheme.borderStrong))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if share.speaker == automaticSelf {
                Button(MeetingText.voiceNotSelf.text) { notSelf() }
            }
        }
        .help(String(format: MeetingText.speakerChipHelp.text, name, share.percent, share.lines))
        .accessibilityValue(selected ? MeetingText.toggleOn.text : MeetingText.toggleOff.text)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(MeetingTheme.tertiary)
            TextField(MeetingText.roomSearch.text, text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { step(forward: true) }
                .onKeyPress(.return, phases: .down) { press in
                    // 日本語の変換中の Return は確定に使う
                    guard !TextComposition.active else { return .ignored }
                    step(forward: !press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Text(TranscriptLayout.position(hitIndex, count: hits.count))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(hits.isEmpty ? MeetingTheme.warning : MeetingTheme.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Button(MeetingText.searchPrevious.text, systemImage: "chevron.up") { step(forward: false) }
                    .buttonStyle(ToolButtonStyle(size: 22))
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(hits.isEmpty)
                    .help(MeetingText.searchPrevious.text)
                Button(MeetingText.searchNext.text, systemImage: "chevron.down") { step(forward: true) }
                    .buttonStyle(ToolButtonStyle(size: 22))
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(hits.isEmpty)
                    .help(MeetingText.searchNext.text)
                Button(MeetingText.searchClear.text, systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(MeetingTheme.tertiary)
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(width: query.isEmpty ? 240 : 300, height: 32)
        .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused ? MeetingTheme.accent : MeetingTheme.borderStrong))
        .background {
            // ⌘F でこの会議の中の検索へ
            Button(MeetingText.searchFocusRoom.text) { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .help(MeetingText.searchFocusRoom.text)
    }

    private func step(forward: Bool) {
        hitIndex = TranscriptLayout.step(hitIndex, count: hits.count, forward: forward)
    }
}

/// 同じ人の続けての発言のまとまり（話者の丸・名前・時刻・番号と、発言の段落）。マウスを乗せると右上に道具が出る
struct TranscriptGroupView: View {
    let group: TranscriptLayout.Group
    let data: MeetingDetailData
    let room: MeetingFeature.Room
    let hits: Set<Int>
    let currentHit: Int?
    let edits: TranscriptEditActions?
    let addToGlossary: (String) -> Void
    let copied: (Int) -> Void
    @State private var hovering = false
    /// 道具が向く行（マウスの下の段落。無ければ最初の行）
    @State private var target: Int?

    private var name: String { data.names.name(for: group.speaker, data.naming) }
    private var targetLine: NumberedLine? {
        group.lines.first { $0.number == target } ?? group.lines.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(MeetingDisplay.speakerInitial(name, speaker: group.speaker))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MeetingTheme.onAccent)
                .frame(width: 30, height: 30)
                .background(SpeakerStyle.color(group.speaker), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(MeetingTheme.text)
                    if let first = group.lines.first {
                        Text(LineNumbering.clock(first.utterance.start)).foregroundStyle(MeetingTheme.secondary)
                    }
                    Text(TranscriptLayout.numberRange(group)).foregroundStyle(Color(hex: 0x6F727A))
                    if group.lines.contains(where: { data.editedLines.contains($0.utterance.id) }) {
                        Text(MeetingText.lineEdited.text)
                            .font(.system(size: 11))
                            .foregroundStyle(MeetingTheme.accent)
                            .padding(.horizontal, 6)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MeetingTheme.accent))
                    }
                }
                .font(.system(size: 12).monospacedDigit())
                .padding(.trailing, 150)
                ForEach(group.lines) { line in
                    paragraph(line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(hovering ? MeetingTheme.raised : Color.clear, in: .rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if hovering, let line = targetLine {
                tools(line).padding(8)
            }
        }
        .onHover { inside in
            hovering = inside
            if !inside { target = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityActions { accessibilityTools }
    }

    @ViewBuilder private func paragraph(_ line: NumberedLine) -> some View {
        let highlighted = room.highlighted.contains(line.number)
        let current = currentHit == line.number
        let hit = hits.contains(line.number)
        VStack(alignment: .leading, spacing: 4) {
            if let edits, let draft = room.lineDraft, draft.lineID == line.utterance.id {
                LineEditor(draft: draft, edits: edits)
            } else {
                TranscriptBodyText(text: line.utterance.text)
            }
            if room.showsTranslation, let translated = data.translations[line.utterance.id] {
                TranslatedText(text: translated)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            current ? MeetingTheme.searchCurrent : highlighted ? MeetingTheme.evidence
                : hit ? MeetingTheme.accent.opacity(0.07)
                : (hovering && group.lines.count > 1 && targetLine?.number == line.number ? MeetingTheme.raisedStrong : Color.clear),
            in: .rect(cornerRadius: 6)
        )
        .overlay(alignment: .leading) {
            if current { Rectangle().fill(MeetingTheme.accent).frame(width: 2).padding(.vertical, 2) }
        }
        .padding(.horizontal, -6)
        .animation(.easeOut(duration: 0.6), value: highlighted)
        .onHover { if $0 { target = line.number } }
        .contextMenu { menu(line) }
        .accessibilityLabel("#\(line.number) \(name) \(LineNumbering.clock(line.utterance.start)) \(line.utterance.text)")
    }

    private func others(_ line: NumberedLine) -> [SpeakerLabel] {
        guard line.utterance.channel.isNumbered else { return [] }
        return TranscriptEditDisplay.speakers(data.lines, channel: line.utterance.channel).filter { $0 != line.utterance.speaker }
    }

    private func tools(_ line: NumberedLine) -> some View {
        HoverToolbar {
            Button(MeetingText.lineCopy.text, systemImage: "doc.on.doc") { copy(line) }
                .buttonStyle(ToolButtonStyle())
                .help(MeetingText.lineCopy.text)
            if let edits {
                Button(MeetingText.lineEditShort.text, systemImage: "pencil") { edits.send(.lineEditTapped(line.utterance.id)) }
                    .buttonStyle(ToolButtonStyle())
                    .help(MeetingText.lineEditShort.text)
            }
            Button {
                addToGlossary(TranscriptSelection.current() ?? line.utterance.text)
            } label: {
                Text("あ").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(ToolButtonStyle())
            .help(MeetingText.lineToGlossary.text)
            .accessibilityLabel(MeetingText.lineToGlossary.text)
            if let edits, !others(line).isEmpty {
                Menu {
                    ForEach(others(line), id: \.self) { speaker in
                        Button(data.names.name(for: speaker, data.naming)) { edits.send(.speakerChosen(line.utterance.id, speaker)) }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 28)
                .help(MeetingText.lineSpeaker.text)
                .accessibilityLabel(MeetingText.lineSpeaker.text)
            }
            if let edits, data.editedLines.contains(line.utterance.id) {
                Button(MeetingText.lineRevert.text, systemImage: "arrow.uturn.backward") { edits.send(.lineReverted(line.utterance.id)) }
                    .buttonStyle(ToolButtonStyle())
                    .help(MeetingText.lineRevert.text)
            }
        }
    }

    private func copy(_ line: NumberedLine) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line.utterance.text, forType: .string)
        copied(line.number)
    }

    @ViewBuilder private func menu(_ line: NumberedLine) -> some View {
        Button(MeetingText.lineCopy.text) { copy(line) }
        Button(MeetingText.glossaryAddFromTranscript.text) {
            addToGlossary(TranscriptSelection.current() ?? line.utterance.text)
        }
        if let edits {
            Button(MeetingText.lineEdit.text) { edits.send(.lineEditTapped(line.utterance.id)) }
            if !others(line).isEmpty {
                Menu(MeetingText.lineSpeaker.text) {
                    ForEach(others(line), id: \.self) { speaker in
                        Button(data.names.name(for: speaker, data.naming)) { edits.send(.speakerChosen(line.utterance.id, speaker)) }
                    }
                }
            }
            if data.editedLines.contains(line.utterance.id) {
                Button(MeetingText.lineRevert.text) { edits.send(.lineReverted(line.utterance.id)) }
            }
        }
    }

    /// 読み上げからも道具を使えるように（最初の行に向ける）
    @ViewBuilder private var accessibilityTools: some View {
        if let line = group.lines.first {
            Button(MeetingText.lineCopy.text) { copy(line) }
            if let edits {
                Button(MeetingText.lineEditShort.text) { edits.send(.lineEditTapped(line.utterance.id)) }
            }
        }
    }
}

struct LineEditor: View {
    let draft: LineDraft
    let edits: TranscriptEditActions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(MeetingText.lineEdit.text, text: Binding(get: { draft.text }, set: { edits.send(.lineTextChanged($0)) }), axis: .vertical)
            HStack {
                Spacer()
                Button(MeetingText.cancel.text) { edits.send(.lineEditCancelled) }
                Button(MeetingText.save.text) { edits.send(.lineEditSaveTapped) }
                    .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(6)
        .background(MeetingTheme.accent.opacity(0.08), in: .rect(cornerRadius: MeetingTheme.radius))
    }
}

struct SpeakerMergeSheet: View {
    let draft: MergeDraft
    let speakers: [SpeakerLabel]
    let names: SpeakerNames
    let naming: SpeakerNaming
    let edits: TranscriptEditActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MeetingText.speakerMergeTitle.text).font(.headline)
            Text(MeetingText.speakerMergeNote.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker(MeetingText.speakerMergeFrom.text, selection: Binding(get: { draft.from }, set: { edits.send(.mergeFromChanged($0)) })) {
                Text("—").tag(SpeakerLabel?.none)
                ForEach(speakers, id: \.self) { speaker in Text(names.name(for: speaker, naming)).tag(SpeakerLabel?.some(speaker)) }
            }
            Picker(MeetingText.speakerMergeInto.text, selection: Binding(get: { draft.into }, set: { edits.send(.mergeIntoChanged($0)) })) {
                Text("—").tag(SpeakerLabel?.none)
                ForEach(speakers.filter { speaker in speaker != draft.from && (draft.from.map { $0.channel == speaker.channel } ?? true) }, id: \.self) { speaker in
                    Text(names.name(for: speaker, naming)).tag(SpeakerLabel?.some(speaker))
                }
            }
            HStack {
                Spacer()
                Button(MeetingText.cancel.text, role: .cancel) { edits.send(.mergeCancelled) }
                    .keyboardShortcut(.cancelAction)
                Button(MeetingText.speakerMergeConfirm.text) { edits.send(.mergeConfirmed) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.change == nil)
            }
        }
        .padding(16)
        .frame(minWidth: 380)
    }
}
