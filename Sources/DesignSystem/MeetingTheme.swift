import AppKit
import SwiftUI

/// 色と余白のトークン。画面側は色の値を直接書かず、ここを通す。
/// 常に暗い見た目（目にやさしい黒）。強調は Solanthus の水色（単色 #7CCBF0）、押してほしい所だけ水色のグラデーション
public enum MeetingTheme {
    // 地と面
    public static let background = Color(hex: 0x111214)
    public static let sidebar = Color(hex: 0x0C0D0F)
    public static let panel = Color(hex: 0x0F1012)
    public static let raised = Color(hex: 0x15171A)
    public static let raisedStrong = Color(hex: 0x1D1F23)
    public static let hover = Color(hex: 0x17191C)
    public static let userBubble = Color(hex: 0x1F2226)
    public static let border = Color(hex: 0x222428)
    public static let borderStrong = Color(hex: 0x2A2C31)

    // 文字
    public static let text = Color(hex: 0xE6E6E8)
    public static let body = Color(hex: 0xD9DADD)
    public static let textMuted = Color(hex: 0xB4B6BC)
    public static let secondary = Color(hex: 0x9A9CA3)
    public static let tertiary = Color(hex: 0x8A8D94)
    /// 水色・グラデーションの上の文字
    public static let onAccent = Color(hex: 0x0B1620)

    // 強調
    public static let accent = Color(hex: 0x7CCBF0)
    public static let brandGradient = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x00A0E9), location: 0),
            .init(color: Color(hex: 0x5CC0F0), location: 0.55),
            .init(color: Color(hex: 0xA8DCF5), location: 1),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )
    /// Ask の根拠に当たった行
    public static let evidence = Color(hex: 0x00A0E9).opacity(0.10)

    // 状態
    public static let recording = Color(hex: 0xE5484D)
    public static let recordingHover = Color(hex: 0xD13438)
    public static let recordingBar = Color(hex: 0x1C1214)
    public static let recordingBorder = Color(hex: 0x3A2023)
    public static let recordingLabel = Color(hex: 0xFF8A8E)
    public static let success = Color(hex: 0x46A758)
    public static let meter = Color(hex: 0x8FD19E)
    public static let warning = Color(hex: 0xF0A04B)
    public static let danger = Color(hex: 0xE5484D)
    public static let toolText = secondary

    // 話者の丸（自分は水色）
    public static let speakerColors: [Color] = [
        Color(hex: 0xE8B07C), Color(hex: 0xB9A3E3), Color(hex: 0x8FD19E), Color(hex: 0xF2A7C3), Color(hex: 0xE6D48A), Color(hex: 0x9FC4E8),
    ]

    // 余白と角
    public static let spacing: CGFloat = 12
    public static let spacingLarge: CGFloat = 20
    public static let radius: CGFloat = 10
    public static let badgeRadius: CGFloat = 5

    /// 全部の窓（設定・パネル・メニューも）を暗い見た目にする
    @MainActor public static func applyAppearance() {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }
}

extension Color {
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// 水色のグラデーションで塗った主ボタン（録音する・送る）
public struct BrandButtonStyle: ButtonStyle {
    var height: CGFloat

    public init(height: CGFloat = 40) { self.height = height }

    public func makeBody(configuration: Configuration) -> some View {
        BrandButtonBody(configuration: configuration, height: height)
    }

    private struct BrandButtonBody: View {
        let configuration: Configuration
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeetingTheme.onAccent)
                .padding(.horizontal, 14)
                .frame(minHeight: height)
                .background(MeetingTheme.brandGradient, in: .rect(cornerRadius: 10))
                .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
                .contentShape(.rect)
        }
    }
}

/// 枠だけの控えめなボタン（会議の画面の上の操作）
public struct GhostButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        GhostBody(configuration: configuration)
    }

    private struct GhostBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(MeetingTheme.body)
                .padding(.horizontal, 11)
                .frame(minHeight: 32)
                .background(hovering || configuration.isPressed ? MeetingTheme.raisedStrong : Color.clear, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(.rect)
                .onHover { hovering = $0 }
        }
    }
}

/// 丸い小さなボタン（定型の問い）
public struct ChipButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration)
    }

    private struct ChipBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 12))
                .foregroundStyle(hovering ? MeetingTheme.text : MeetingTheme.textMuted)
                .padding(.horizontal, 11)
                .frame(minHeight: 28)
                .overlay(Capsule().strokeBorder(hovering ? Color(hex: 0x3A3D43) : MeetingTheme.borderStrong))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(.capsule)
                .onHover { hovering = $0 }
        }
    }
}

/// 暗い地の入力欄（検索・質問）
public struct DarkFieldModifier: ViewModifier {
    var height: CGFloat

    public func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(minHeight: height)
            .background(MeetingTheme.raised, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MeetingTheme.borderStrong))
    }
}

extension View {
    public func darkField(height: CGFloat = 34) -> some View {
        modifier(DarkFieldModifier(height: height))
    }

    /// 文字を水色のグラデーションで塗る（✦ の印）
    public func brandGradientText() -> some View {
        foregroundStyle(MeetingTheme.brandGradient)
    }
}
