import AppKit
import ComposableArchitecture
import MeetingFeature
import Observation
import SwiftUI

@MainActor
final class MeetingFloatingPanel {
    private static let margin: CGFloat = 16
    private static let autosaveName = "meeting-floating"
    private let store: StoreOf<MeetingFeature>
    private let panel: FloatingNSPanel
    private let hosting: NSHostingView<MeetingFloatingView>
    private var placed = false

    init(store: StoreOf<MeetingFeature>) {
        self.store = store
        panel = FloatingNSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 60),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        hosting = NSHostingView(rootView: MeetingFloatingView(store: store) {
            NSApp.activate()
            if let id = store.liveRoomID { store.send(.openTapped(id)) }
        })
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.contentView = hosting
        placed = panel.setFrameUsingName(Self.autosaveName)
        panel.setFrameAutosaveName(Self.autosaveName)
    }

    func start() {
        track()
    }

    private func track() {
        let content = withObservationTracking {
            (store.floatingContent, store.floating.collapsed, store.utterances.count, store.askContinue != nil, store.detection.prompt)
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        content.0 == .hidden ? panel.orderOut(nil) : show()
    }

    private func show() {
        fit()
        if !placed, let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - Self.margin, y: screen.maxY - panel.frame.height - Self.margin))
            placed = true
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func fit() {
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0, size != panel.frame.size else { return }
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
    }
}

final class FloatingNSPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
