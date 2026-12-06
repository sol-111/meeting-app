import ComposableArchitecture
import MeetingFeature
import Observation
import SwiftUI

@MainActor
final class MeetingWindowRouter {
    private let store: StoreOf<MeetingFeature>
    private var open: OpenWindowAction?

    init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    func start() {
        track()
    }

    func attach(_ open: OpenWindowAction) {
        guard self.open == nil else { return }
        self.open = open
        flush(store.windowRequests)
    }

    private func track() {
        let ids = withObservationTracking {
            store.windowRequests
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        flush(ids)
    }

    private func flush(_ ids: [String]) {
        guard let open, !ids.isEmpty else { return }
        NSApp.activate()
        for id in ids { open(value: MeetingFeature.WindowID(meetingID: id)) }
        store.send(.windowsOpened(ids))
    }
}

private struct WindowRouterAttach: ViewModifier {
    let router: MeetingWindowRouter
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { router.attach(openWindow) }
    }
}

extension View {
    func attachWindowRouter(_ router: MeetingWindowRouter) -> some View {
        modifier(WindowRouterAttach(router: router))
    }
}
