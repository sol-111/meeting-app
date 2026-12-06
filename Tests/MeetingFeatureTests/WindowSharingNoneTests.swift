import AppKit
import SwiftUI
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct WindowSharingNoneTests {
    @Test func 載っている間だけ窓を共有に出さず外れたら元に戻す() {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSView()
        window.contentView = host
        #expect(window.sharingType == .readOnly)
        let view = WindowSharingNone.SharingNoneView()
        host.addSubview(view)
        #expect(window.sharingType == .none)
        view.removeFromSuperview()
        #expect(window.sharingType == .readOnly)
    }

    @Test func SwiftUIの窓に載せても共有に出さない() {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: Color.clear.background(WindowSharingNone()))
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        #expect(window.sharingType == .none)
    }
}
