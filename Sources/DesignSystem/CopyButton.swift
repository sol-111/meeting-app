import SwiftUI

/// 文をクリップボードに写すボタン。押すとトースト（`CopyFeedback`）で「コピーしました」を出す
public struct CopyButton: View {
    let title: String
    let text: @MainActor () -> String

    public init(_ title: String, text: @escaping @MainActor () -> String) {
        self.title = title
        self.text = text
    }

    public var body: some View {
        Button(title, systemImage: "doc.on.doc") { CopyFeedback.copy(text()) }
    }
}
