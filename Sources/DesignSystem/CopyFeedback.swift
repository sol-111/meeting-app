import AppKit
import SwiftUI

/// コピーしたときのトースト。前に出ている窓の下に「コピーしました」を短く出して消える
/// （ボタンでもメニューでも同じ知らせにする。メニューは押すと閉じるので、押した所に印を出せない）
@MainActor
public enum CopyFeedback {
    /// 出しておく長さ（秒）と、消えるまでの長さ（秒）
    static let visibleSeconds = 1.2
    static let fadeSeconds = 0.25
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    /// 文をクリップボードに写し、知らせを出す
    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show()
    }

    public static func show(_ message: String = "コピーしました") {
        let hosting = NSHostingView(rootView: Label(message, systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: .capsule))
        let size = hosting.fittingSize
        let shown = panel ?? makePanel()
        panel = shown
        shown.contentView = hosting
        shown.setContentSize(size)
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            let frame = window.frame
            shown.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 40))
        }
        shown.alphaValue = 1
        shown.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task {
            do {
                try await Task.sleep(for: .seconds(visibleSeconds))
            } catch {
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeSeconds
                shown.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in shown.orderOut(nil) }
            }
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        return panel
    }
}
