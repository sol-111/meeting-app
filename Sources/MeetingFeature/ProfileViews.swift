import AppKit
import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI
import TranscriptDomain
import UniformTypeIdentifiers

/// 画面に出す自分のようす（名前とアイコン）。窓の根で入れて、話者の丸が読む
public struct SelfProfileValue: Equatable, Sendable {
    public var name: String
    public var avatar: Data?
    public var revision: Int

    public init(name: String = VoiceSelfNaming.name, avatar: Data? = nil, revision: Int = 0) {
        self.name = name
        self.avatar = avatar
        self.revision = revision
    }

    init(_ state: ProfileFeature.State) {
        self.init(name: state.displayName, avatar: state.avatar, revision: state.revision)
    }
}

extension EnvironmentValues {
    @Entry public var selfProfile = SelfProfileValue()
}

extension View {
    /// 自分の名前とアイコンを窓の中に配る（初めの 1 回は置き場から読む）
    func selfProfile(_ store: StoreOf<MeetingFeature>) -> some View {
        environment(\.selfProfile, SelfProfileValue(store.profile))
            .task { store.send(.profile(.task)) }
    }
}

/// アイコンの画像を 1 度だけ作って使い回す（替えたら `revision` が変わる）
@MainActor
enum AvatarCache {
    private static var cached: (revision: Int, image: NSImage)?

    static func image(_ profile: SelfProfileValue) -> NSImage? {
        guard let data = profile.avatar else { return nil }
        if let cached, cached.revision == profile.revision { return cached.image }
        guard let image = NSImage(data: data) else { return nil }
        cached = (profile.revision, image)
        return image
    }
}

/// 自分のアイコン。画像が無ければ、水色のグラデーションの丸に白い人の形
public struct SelfAvatarView: View {
    let size: CGFloat
    var override: SelfProfileValue?
    @Environment(\.selfProfile) private var environmentProfile

    public init(size: CGFloat) {
        self.size = size
    }

    init(size: CGFloat, profile: SelfProfileValue) {
        self.size = size
        override = profile
    }

    public var body: some View {
        let profile = override ?? environmentProfile
        Group {
            if let image = AvatarCache.image(profile) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                DefaultAvatar(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// 初めのアイコン
struct DefaultAvatar: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(MeetingTheme.brandGradient)
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
                .offset(y: size * 0.04)
        }
    }
}

/// 話者の丸。自分は自分のアイコン、ほかの人は名前の頭の字と話者の色
struct SpeakerAvatar: View {
    let speaker: SpeakerLabel
    let name: String
    let isSelf: Bool
    var size: CGFloat = 30

    var body: some View {
        if isSelf {
            SelfAvatarView(size: size)
        } else {
            Text(MeetingDisplay.speakerInitial(name, speaker: speaker))
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(MeetingTheme.onAccent)
                .frame(width: size, height: size)
                .background(SpeakerStyle.color(speaker), in: .circle)
                .accessibilityHidden(true)
        }
    }
}

/// 設定の窓（一般）の「自分」。名前とアイコン（全部の会議で共通）
public struct SelfProfileSection: View {
    @Bindable var store: StoreOf<ProfileFeature>
    @State private var cropping: CroppingImage?
    @State private var dropTargeted = false
    @FocusState private var nameFocused: Bool

    public init(store: StoreOf<ProfileFeature>) {
        self.store = store
    }

    public var body: some View {
        Section(MeetingText.profileSection.text) {
            HStack(alignment: .center, spacing: 16) {
                SelfAvatarView(size: 64, profile: SelfProfileValue(store.state))
                    .overlay(Circle().strokeBorder(dropTargeted ? MeetingTheme.accent : MeetingTheme.borderStrong, lineWidth: dropTargeted ? 2 : 1))
                    .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { providers in
                        drop(providers)
                    }
                    .help(MeetingText.profileAvatarDropHelp.text)
                    .accessibilityElement()
                    .accessibilityLabel(MeetingText.profileAvatar.text)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button(MeetingText.profileAvatarPick.text, systemImage: "photo") { pick() }
                        if store.avatar != nil {
                            Button(MeetingText.profileAvatarRemove.text) { store.send(.avatarRemoveTapped) }
                                .buttonStyle(.plain)
                                .foregroundStyle(MeetingTheme.secondary)
                        }
                    }
                    Text(MeetingText.profileAvatarHint.text)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            TextField(MeetingText.profileName.text, text: Binding(get: { store.name }, set: { store.send(.nameEdited($0)) }), prompt: Text(VoiceSelfNaming.name))
                .focused($nameFocused)
                .onSubmit { store.send(.nameCommitted) }
                .onChange(of: nameFocused) { _, focused in
                    if !focused { store.send(.nameCommitted) }
                }
                .disabled(store.saving)
            Text(MeetingText.profileNameHint.text)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let notice = store.notice {
                Text(Self.text(notice))
                    .font(.callout)
                    .foregroundStyle(Self.isFailure(notice) ? MeetingTheme.warning : MeetingTheme.success)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await store.send(.task).finish() }
        .onDisappear { if store.notice != nil { store.send(.noticeDismissed) } }
        .sheet(item: $cropping) { item in
            AvatarCropSheet(image: item.image) { jpeg in
                cropping = nil
                store.send(.avatarRendered(jpeg))
            } failed: { failure in
                cropping = nil
                store.send(.avatarFailed(failure))
            } cancel: {
                cropping = nil
            }
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = MeetingText.profileAvatarPick.text
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    private func open(_ url: URL) {
        do throws(AvatarImage.Failure) {
            cropping = CroppingImage(image: try AvatarImage.load(url))
        } catch {
            store.send(.avatarFailed(error))
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in open(url) }
            }
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data else { return }
            Task { @MainActor in
                do throws(AvatarImage.Failure) {
                    cropping = CroppingImage(image: try AvatarImage.load(data))
                } catch {
                    store.send(.avatarFailed(error))
                }
            }
        }
        return true
    }

    static func text(_ notice: ProfileFeature.Notice) -> String {
        switch notice {
        case let .nameSaved(rewritten): String(format: MeetingText.profileNameSaved.text, rewritten)
        case .avatarSaved: MeetingText.profileAvatarSaved.text
        case .avatarRemoved: MeetingText.profileAvatarRemoved.text
        case .avatarFailed(.tooLarge): MeetingText.profileAvatarTooLarge.text
        case .avatarFailed(.unreadable), .avatarFailed(.encode): MeetingText.profileAvatarUnreadable.text
        case .writeFailed: MeetingText.profileWriteFailed.text
        }
    }

    static func isFailure(_ notice: ProfileFeature.Notice) -> Bool {
        switch notice {
        case .nameSaved, .avatarSaved, .avatarRemoved: false
        case .avatarFailed, .writeFailed: true
        }
    }
}

struct CroppingImage: Identifiable {
    let id = UUID()
    let image: CGImage
}

/// 正方形に切り抜く画面。丸の中が使われる。動かして位置、つまみで大きさ
struct AvatarCropSheet: View {
    static let viewport: CGFloat = 240
    let image: CGImage
    let done: (Data) -> Void
    let failed: (AvatarImage.Failure) -> Void
    let cancel: () -> Void
    @State private var crop = AvatarImage.Crop()
    @State private var dragStart: CGSize?

    init(image: CGImage, done: @escaping (Data) -> Void, failed: @escaping (AvatarImage.Failure) -> Void, cancel: @escaping () -> Void) {
        self.image = image
        self.done = done
        self.failed = failed
        self.cancel = cancel
    }

    private var size: CGSize { CGSize(width: image.width, height: image.height) }

    var body: some View {
        let viewport = Self.viewport
        let scale = AvatarImage.Crop.scale(image: size, viewport: viewport, zoom: crop.zoom)
        VStack(spacing: 16) {
            Text(MeetingText.profileCropTitle.text).font(.headline)
            ZStack {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width * scale, height: size.height * scale)
                    .offset(crop.offset)
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .mask {
                        Rectangle()
                            .overlay(Circle().blendMode(.destinationOut))
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)
                Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1).allowsHitTesting(false)
            }
            .frame(width: viewport, height: viewport)
            .clipped()
            .contentShape(.rect)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let start = dragStart ?? crop.offset
                        dragStart = start
                        crop = AvatarImage.Crop(
                            zoom: crop.zoom,
                            offset: CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                        ).clamped(image: size, viewport: viewport)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel(MeetingText.profileCropArea.text)
            HStack(spacing: 10) {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(MeetingTheme.tertiary)
                Slider(
                    value: Binding(
                        get: { crop.zoom },
                        set: { crop = AvatarImage.Crop(zoom: $0, offset: crop.offset).clamped(image: size, viewport: viewport) }
                    ),
                    in: 1...AvatarImage.maxZoom
                )
                .accessibilityLabel(MeetingText.profileCropZoom.text)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(MeetingTheme.tertiary)
            }
            .frame(width: viewport)
            Text(MeetingText.profileCropHint.text).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(MeetingText.cancel.text, role: .cancel) { cancel() }
                    .keyboardShortcut(.cancelAction)
                Button(MeetingText.profileCropDone.text) {
                    do throws(AvatarImage.Failure) {
                        done(try AvatarImage.render(image, crop: crop, viewport: viewport))
                    } catch {
                        failed(error)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
        .background(WindowSharingNone())
    }
}
