import Foundation

struct TagMenu: Equatable {
    enum Click: Equatable {
        case field
        case list
        case outside
    }

    private(set) var open = false
    private(set) var highlighted: Int?

    func shows(focused: Bool, count: Int) -> Bool {
        focused && open && count > 0
    }

    mutating func textChanged(_ text: String, count: Int) {
        highlighted = nil
        if !text.isEmpty, count > 0 { open = true }
    }

    mutating func optionsChanged(count: Int) {
        if count == 0 { close() }
    }

    mutating func clicked(_ click: Click, count: Int) {
        switch click {
        case .field: if count > 0 { open = true }
        case .list: break
        case .outside: close()
        }
    }

    mutating func arrow(_ step: Int, count: Int, composing: Bool) -> Bool {
        guard !composing, count > 0 else { return false }
        guard open else {
            guard step > 0 else { return false }
            open = true
            return true
        }
        let next = highlighted.map { $0 + step } ?? (step > 0 ? 0 : count - 1)
        highlighted = min(max(next, 0), count - 1)
        return true
    }

    mutating func escape(count: Int, composing: Bool) -> Bool {
        guard !composing, open, count > 0 else { return false }
        close()
        return true
    }

    mutating func close() {
        open = false
        highlighted = nil
    }
}
