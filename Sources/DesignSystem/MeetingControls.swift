import SwiftUI

// 横展開のルール（試作「会議の画面（改）」の注記）を部品にしたもの
// 1. 消す・捨てる操作は赤。押す前に確かめ、ほかの操作と線で区切る
// 2. ボタンは3段階：グラデ（BrandButtonStyle）＝いちばん押してほしい1つ／枠付き（GhostButtonStyle）＝よく使う／記号だけ（ToolButtonStyle）＝たまに使う
// 3. 右クリックでしか出ない操作は、マウスを乗せたら見える小さな道具（HoverToolbar）に出す
// 4. オン・オフは今どちらかが一目で分かる形（OnOffSegment）
// 5. 何かしたら下に短い知らせ（ToastBar：できたこと＋元に戻す）

extension MeetingTheme {
    /// 消す操作の枠（試作の #4A2427）
    public static let dangerBorder = Color(hex: 0x4A2427)
    /// 消す操作の字と記号（試作の #FF8A8E）
    public static let dangerLabel = Color(hex: 0xFF8A8E)
    /// 浮かぶ道具・知らせの地
    public static let floatingSurface = Color(hex: 0x1A1C20)
    /// 検索の今の当たり
    public static let searchCurrent = Color(hex: 0x00A0E9).opacity(0.20)
    /// 区切りの縦線
    public static let separator = borderStrong
}

/// 記号だけの枠付きボタン（34pt 四方。全文のコピーなど）
public struct GhostIconButtonStyle: ButtonStyle {
    var size: CGFloat

    public init(size: CGFloat = 34) { self.size = size }

    public func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, size: size)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let size: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 14))
                .foregroundStyle(MeetingTheme.body)
                .frame(width: size, height: size)
                .background(hovering || configuration.isPressed ? MeetingTheme.raisedStrong : Color.clear, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hovering ? Color(hex: 0x3A3D43) : MeetingTheme.borderStrong))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}

/// 消す・捨てる操作（赤い字と記号。`bordered` なら赤い枠も付ける）
public struct DangerButtonStyle: ButtonStyle {
    var bordered: Bool
    var size: CGFloat?

    /// `size` を渡すと記号だけの四角いボタン、nil なら字と記号のボタン
    public init(bordered: Bool = true, size: CGFloat? = 34) {
        self.bordered = bordered
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, bordered: bordered, size: size)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let bordered: Bool
        let size: CGFloat?
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let active = enabled && (hovering || configuration.isPressed)
            labelBody
                .foregroundStyle(MeetingTheme.dangerLabel)
                .background(active ? MeetingTheme.danger.opacity(0.16) : Color.clear, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(bordered ? (active ? MeetingTheme.danger : MeetingTheme.dangerBorder) : (active ? MeetingTheme.danger.opacity(0.5) : Color.clear))
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }

        @ViewBuilder private var labelBody: some View {
            if let size {
                configuration.label
                    .labelStyle(.iconOnly)
                    .font(.system(size: size > 30 ? 14 : 13))
                    .frame(width: size, height: size)
            } else {
                configuration.label
                    .font(.system(size: 13))
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
            }
        }
    }
}

/// たまに使う操作（記号だけ。マウスを乗せると地が付く）。名前は `.help` と読み上げに添える
public struct ToolButtonStyle: ButtonStyle {
    var size: CGFloat

    public init(size: CGFloat = 28) { self.size = size }

    public func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, size: size)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let size: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 13))
                .foregroundStyle(hovering ? MeetingTheme.text : MeetingTheme.textMuted)
                .frame(width: size, height: size)
                .background(hovering || configuration.isPressed ? MeetingTheme.raisedStrong : Color.clear, in: .rect(cornerRadius: 6))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}

/// マウスを乗せた行に浮かぶ小さな道具の箱
public struct HoverToolbar<Content: View>: View {
    @ViewBuilder var content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(MeetingTheme.floatingSurface, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}

/// 道具の箱の中の区切り（消す操作の前）
public struct ToolSeparator: View {
    public init() {}

    public var body: some View {
        Rectangle().fill(MeetingTheme.separator).frame(width: 1, height: 18).padding(.horizontal, 3).accessibilityHidden(true)
    }
}

/// オフ・オンを並べた切り替え（今どちらかが一目で分かる）
public struct OnOffSegment: View {
    let title: String
    let offLabel: String
    let onLabel: String
    @Binding var isOn: Bool

    public init(_ title: String, off: String = "オフ", on: String = "オン", isOn: Binding<Bool>) {
        self.title = title
        offLabel = off
        onLabel = on
        _isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 0) {
            Text(title)
                .foregroundStyle(MeetingTheme.secondary)
                .padding(.horizontal, 10)
            segment(offLabel, selected: !isOn) { isOn = false }
            segment(onLabel, selected: isOn) { isOn = true }
        }
        .font(.system(size: 13))
        .frame(height: 34)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? onLabel : offLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOn.toggle() }
    }

    private func segment(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .fontWeight(selected ? .medium : .regular)
                .foregroundStyle(selected ? (isOn ? MeetingTheme.onAccent : MeetingTheme.text) : MeetingTheme.secondary)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .background(selected ? (isOn ? MeetingTheme.accent : MeetingTheme.raisedStrong) : Color.clear)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// 窓の下に出る短い知らせ（できたこと＋元に戻す）。`seconds` たつと `dismiss` を呼ぶ
public struct ToastBar: View {
    let id: Int
    let text: String
    let undoLabel: String?
    let undo: (() -> Void)?
    let dismiss: () -> Void
    var seconds: Double
    var tint: Color

    public init(id: Int, text: String, undoLabel: String? = nil, undo: (() -> Void)? = nil, tint: Color = MeetingTheme.success, seconds: Double = 6, dismiss: @escaping () -> Void) {
        self.text = text
        self.id = id
        self.undoLabel = undoLabel
        self.undo = undo
        self.tint = tint
        self.seconds = seconds
        self.dismiss = dismiss
    }

    public var body: some View {
        HStack(spacing: 12) {
            Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(MeetingTheme.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let undo, let undoLabel {
                Button(undoLabel, action: undo)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MeetingTheme.accent)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .contentShape(.rect)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(MeetingTheme.tertiary)
            .accessibilityLabel("閉じる")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .background(MeetingTheme.raisedStrong, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MeetingTheme.borderStrong))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isStaticText)
        .task(id: id) {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}

/// 横に並べて、はみ出したら次の行へ送る（誤りの形の札など）
public struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    public init(spacing: CGFloat = 6, lineSpacing: CGFloat = 6) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let next = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, next > width {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
