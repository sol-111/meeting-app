import SwiftUI

public struct RefChip: View {
    let label: String
    let action: () -> Void

    public init(number: Int, action: @escaping () -> Void) {
        label = "#\(number)"
        self.action = action
    }

    public init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(MeetingTheme.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(MeetingTheme.accent.opacity(0.12), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
