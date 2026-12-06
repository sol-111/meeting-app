import SwiftUI

public struct StatusBadge: View {
    public enum Tone: Sendable {
        case neutral
        case running
        case success
        case failure

        var tint: Color {
            switch self {
            case .neutral: .secondary
            case .running: MeetingTheme.accent
            case .success: MeetingTheme.success
            case .failure: MeetingTheme.danger
            }
        }

        var symbol: String? {
            switch self {
            case .neutral, .running: nil
            case .success: "checkmark"
            case .failure: "xmark"
            }
        }
    }

    let text: String
    let tone: Tone

    public init(_ text: String, tone: Tone) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: 4) {
            if tone == .running {
                ProgressView().controlSize(.mini)
            } else if let symbol = tone.symbol {
                Image(systemName: symbol).font(.caption2.weight(.bold))
            }
            Text(text).font(.caption2.weight(.medium))
        }
        .foregroundStyle(tone.tint)
        .padding(.horizontal, tone == .running ? 0 : 6)
        .padding(.vertical, 2)
        .background(tone == .running ? Color.clear : tone.tint.opacity(0.12), in: .rect(cornerRadius: MeetingTheme.badgeRadius))
        .fixedSize()
    }
}
