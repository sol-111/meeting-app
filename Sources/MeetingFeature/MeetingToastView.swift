import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 窓の下の短い知らせ（その窓あての物だけ出す）
struct MeetingToastOverlay: ViewModifier {
    let store: StoreOf<MeetingFeature>
    let place: MeetingToast.Place

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let toast = store.toast, toast.place == place {
                    ToastBar(
                        id: toast.id,
                        text: MeetingMessages.toast(toast.message),
                        undoLabel: toast.undo == nil ? nil : MeetingText.undo.text,
                        undo: toast.undo == nil ? nil : { store.send(.toast(.undoTapped(toast.id))) }
                    ) { store.send(.toast(.dismissed(toast.id))) }
                    .padding(.bottom, 24)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: store.toast?.id)
    }
}

extension View {
    func meetingToast(_ store: StoreOf<MeetingFeature>, at place: MeetingToast.Place) -> some View {
        modifier(MeetingToastOverlay(store: store, place: place))
    }
}
