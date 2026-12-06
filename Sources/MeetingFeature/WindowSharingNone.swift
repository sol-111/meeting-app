import AppKit
import SwiftUI

public struct WindowSharingNone: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        SharingNoneView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? SharingNoneView)?.apply()
    }

    final class SharingNoneView: NSView {
        private weak var hiddenWindow: NSWindow?
        private var previous: NSWindow.SharingType = .readOnly

        func apply() {
            guard let window, hiddenWindow !== window else { return }
            restore()
            previous = window.sharingType
            window.sharingType = .none
            hiddenWindow = window
        }

        private func restore() {
            hiddenWindow?.sharingType = previous
            hiddenWindow = nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== hiddenWindow { restore() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
    }
}
