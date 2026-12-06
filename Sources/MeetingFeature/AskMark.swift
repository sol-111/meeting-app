import DesignSystem
import SwiftUI

/// Ask の印（答えの頭と見出し）。水色のグラデーションの ✦。考えている間はくるくるに替える
struct AskMark: View {
    let size: CGFloat
    let thinking: Bool

    var body: some View {
        Group {
            if thinking {
                ProgressView().controlSize(.small)
            } else {
                Text("✦")
                    .font(.system(size: size * 0.8, weight: .semibold))
                    .brandGradientText()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
