import ComposableArchitecture
import DesignSystem
import MeetingDomain
import SwiftUI

public struct QuickOpenView: View {
    let store: StoreOf<MeetingFeature>
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openGuide) private var openGuide
    @Environment(\.openMeetingList) private var openList

    public init(store: StoreOf<MeetingFeature>) {
        self.store = store
    }

    private var items: [QuickOpenItem] {
        QuickOpen.items(query, meetings: store.meetings, context: store.quickOpenContext)
    }

    public var body: some View {
        let items = items
        VStack(alignment: .leading, spacing: 8) {
            TextField(MeetingText.quickOpenPlaceholder.text, text: $query)
                .font(.system(size: 15))
                .darkField(height: 40)
                .focused($focused)
                .onSubmit { choose(items) }
                .onKeyPress(.downArrow) { arrow(1, items.count) }
                .onKeyPress(.upArrow) { arrow(-1, items.count) }
                .onKeyPress(.escape) {
                    dismiss()
                    return .handled
                }
            if items.isEmpty {
                Text(MeetingText.quickOpenEmpty.text).font(.callout).foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                List(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item, selected: index == selection)
                        .contentShape(.rect)
                        .onTapGesture {
                            selection = index
                            choose(items)
                        }
                        .id(index)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: selection) { _, index in proxy.scrollTo(index) }
            }
        }
        .padding(12)
        .frame(width: 460, height: 360)
        .background(MeetingTheme.background)
        .foregroundStyle(MeetingTheme.text)
        .onAppear {
            query = ""
            selection = 0
            focused = true
        }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    private func row(_ item: QuickOpenItem, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol(item)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(item.title).lineLimit(1)
            Spacer()
            if case let .meeting(_, _, caption) = item {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(selected ? Color(hex: 0x00A0E9).opacity(0.16) : Color.clear, in: .rect(cornerRadius: MeetingTheme.badgeRadius))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func symbol(_ item: QuickOpenItem) -> String {
        switch item {
        case .meeting: "doc.text"
        case .command: "command"
        }
    }

    private func arrow(_ step: Int, _ count: Int) -> KeyPress.Result {
        guard !TextComposition.active else { return .ignored }
        selection = QuickOpen.move(selection, by: step, count: count)
        return .handled
    }

    private func choose(_ items: [QuickOpenItem]) {
        guard !TextComposition.active, items.indices.contains(selection) else { return }
        let item = items[selection]
        dismiss()
        if case let .command(command) = item {
            if command == .guide { openGuide(.meeting) }
            if command.needsList { openList() }
        }
        store.send(.quickOpen(.chosen(item)))
    }
}
