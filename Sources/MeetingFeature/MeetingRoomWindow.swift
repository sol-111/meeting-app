import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI
import TranscriptDomain

public struct MeetingRoomWindow: View {
    @Bindable var store: StoreOf<MeetingFeature>
    let id: String
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.dismiss) private var dismiss

    public init(store: StoreOf<MeetingFeature>, id: String) {
        self.store = store
        self.id = id
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let banner = store.banner {
                BannerNotice(store: store, banner: banner)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
            }
            if store.liveRoomID == id {
                LiveRoomView(store: store)
            } else if let room = store.rooms[id: id], let data = room.data {
                MeetingDetailView(store: store, room: room, data: data)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .meetingToast(store, at: .room(id))
        .selfProfile(store)
        .background(MeetingTheme.background)
        .foregroundStyle(MeetingTheme.text)
        .background(WindowSharingNone())
        .translationInstall(store, host: .room(id))
        .navigationTitle(MeetingDisplay.title(id, meetings: store.meetings, recording: store.recordingMeta))
        .onAppear { store.send(.roomOpened(id)) }
        .onDisappear { store.send(.roomClosed(id)) }
        .onChange(of: store.rooms[id: id] == nil) { _, closed in
            if closed { dismiss() }
        }
        .onChange(of: activeState) { _, active in
            if active == .key { store.send(.translation(.windowActivated)) }
        }
        // 会議の窓から消すときの確認（一覧の窓は、窓の開いていない会議だけ確かめる）
        .confirmationDialog(
            MeetingText.deleteConfirm.text,
            isPresented: Binding(get: { store.deleteCandidate == id }, set: { if !$0 { store.send(.deleteCancelled) } }),
            titleVisibility: .visible
        ) {
            Button(MeetingText.delete.text, role: .destructive) { store.send(.deleteConfirmed) }
            Button(MeetingText.cancel.text, role: .cancel) { store.send(.deleteCancelled) }
        }
    }
}

/// 会議の窓の上（一覧へ戻る・会議名・日時などの一行・操作）
struct RoomHeader<Actions: View>: View {
    let store: StoreOf<MeetingFeature>
    let id: String
    let meta: String
    let tags: [String]
    var showsBack = true
    @ViewBuilder var actions: Actions
    @Environment(\.openMeetingList) private var openMeetingList

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsBack {
                Button {
                    openMeetingList()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text(MeetingText.navAllMeetings.text)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(MeetingTheme.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    MeetingTitleField(store: store, id: id)
                    HStack(spacing: 8) {
                        Text(meta).lineLimit(1)
                        ForEach(tags, id: \.self) { tag in TagLabel(tag: tag) }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(MeetingTheme.secondary)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) { actions }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Rectangle().fill(MeetingTheme.border).frame(height: 1) }
    }
}

struct TagLabel: View {
    let tag: String

    var body: some View {
        Text("# \(tag)")
            .font(.system(size: 12))
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 5))
            .foregroundStyle(MeetingTheme.textMuted)
    }
}

/// 文字起こしの 1 行（話者の丸・名前・時刻・番号・本文）
struct TranscriptRow<Content: View>: View {
    let name: String
    let initial: String
    let color: Color
    let time: String
    var number: Int?
    var edited = false
    var highlighted = false
    var dim = false
    /// 自分の行（丸に自分のアイコンを出す）
    var isSelf = false
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if isSelf {
                    SelfAvatarView(size: 30)
                } else {
                    Text(initial)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MeetingTheme.onAccent)
                        .frame(width: 30, height: 30)
                        .background(color, in: .circle)
                }
            }
            .opacity(dim ? 0.5 : 1)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(dim ? MeetingTheme.tertiary : MeetingTheme.text)
                    Text(time).foregroundStyle(MeetingTheme.secondary)
                    if let number { Text("#\(number)").foregroundStyle(MeetingTheme.tertiary) }
                    if edited { Text(MeetingText.lineEdited.text).foregroundStyle(MeetingTheme.tertiary) }
                }
                .font(.system(size: 12).monospacedDigit())
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(highlighted ? MeetingTheme.evidence : (hovering ? Color(hex: 0x16181B) : Color.clear), in: .rect(cornerRadius: 10))
        .animation(.easeOut(duration: 0.6), value: highlighted)
        .onHover { hovering = $0 }
    }
}

/// 本文の字（15pt・行間ゆったり）
struct TranscriptBodyText: View {
    let text: String
    var dim = false

    var body: some View {
        Text(text)
            .font(.system(size: 15))
            .lineSpacing(7)
            .foregroundStyle(dim ? MeetingTheme.tertiary : MeetingTheme.body)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum SpeakerStyle {
    static func color(_ speaker: SpeakerLabel) -> Color {
        MeetingDisplay.speakerColorIndex(speaker, count: MeetingTheme.speakerColors.count).map { MeetingTheme.speakerColors[$0] } ?? MeetingTheme.accent
    }
}
