import Foundation

public enum HotkeyCommand: String, CaseIterable, Codable, Sendable {
    case toggleRecording
    case toggleFloating
}

public enum HotkeyModifier: String, CaseIterable, Codable, Sendable {
    case control
    case option
    case shift
    case command

    public var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }

    public var carbonMask: UInt32 {
        switch self {
        case .command: 1 << 8
        case .shift: 1 << 9
        case .option: 1 << 11
        case .control: 1 << 12
        }
    }
}

public struct KeyCombo: Codable, Hashable, Sendable {
    public static let maxKeyLength = 3

    public var keyCode: UInt32
    public var key: String
    public var modifiers: Set<HotkeyModifier>

    public init(keyCode: UInt32, key: String, modifiers: Set<HotkeyModifier>) {
        self.keyCode = keyCode
        self.key = key.uppercased()
        self.modifiers = modifiers
    }

    public var display: String {
        HotkeyModifier.allCases.filter(modifiers.contains).map(\.symbol).joined() + key
    }

    public var carbonModifiers: UInt32 {
        modifiers.reduce(0) { $0 | $1.carbonMask }
    }

    public var rejection: HotkeyRejection? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty || key.count > Self.maxKeyLength || key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return .unsupportedKey
        }
        if modifiers.isDisjoint(with: [.command, .control]) { return .needsCommandOrControl }
        return nil
    }
}

public enum HotkeyRejection: Equatable, Sendable, Error {
    case needsCommandOrControl
    case unsupportedKey
    case taken(HotkeyCommand)
}

public struct HotkeySettings: Codable, Equatable, Sendable {
    public static let keyCodeR: UInt32 = 15
    public static let keyCodeF: UInt32 = 3
    public static let defaults: [HotkeyCommand: KeyCombo] = [
        .toggleRecording: KeyCombo(keyCode: keyCodeR, key: "R", modifiers: [.control, .option, .command]),
        .toggleFloating: KeyCombo(keyCode: keyCodeF, key: "F", modifiers: [.control, .option, .command]),
    ]

    public var enabled: Bool
    public private(set) var combos: [HotkeyCommand: KeyCombo]

    public init(enabled: Bool = true, combos: [HotkeyCommand: KeyCombo] = [:]) {
        self.enabled = enabled
        self.combos = Self.defaults.merging(combos.filter { $0.value.rejection == nil }) { _, chosen in chosen }
    }

    public func combo(_ command: HotkeyCommand) -> KeyCombo {
        combos[command] ?? Self.defaults[command] ?? KeyCombo(keyCode: 0, key: "?", modifiers: [])
    }

    public func changing(_ command: HotkeyCommand, to combo: KeyCombo) throws(HotkeyRejection) -> Self {
        if let rejection = combo.rejection { throw rejection }
        if let other = HotkeyCommand.allCases.first(where: { $0 != command && sameKeys(self.combo($0), combo) }) {
            throw .taken(other)
        }
        var next = self
        next.combos[command] = combo
        return next
    }

    public func resetting(_ command: HotkeyCommand) -> Self {
        var next = self
        next.combos[command] = Self.defaults[command]
        for other in HotkeyCommand.allCases where other != command && sameKeys(next.combo(other), next.combo(command)) {
            next.combos[other] = Self.defaults[other]
        }
        return next
    }

    var hasSharedKeys: Bool {
        let commands = HotkeyCommand.allCases
        return commands.indices.contains { i in commands[(i + 1)...].contains { sameKeys(combo(commands[i]), combo($0)) } }
    }

    private func sameKeys(_ a: KeyCombo, _ b: KeyCombo) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    enum CodingKeys: String, CodingKey {
        case enabled, combos
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        let stored = (try? c.decodeIfPresent([String: KeyCombo].self, forKey: .combos)) ?? [:]
        let combos = Dictionary(stored.compactMap { name, combo in HotkeyCommand(rawValue: name).map { ($0, combo) } }) { first, _ in first }
        self.init(enabled: enabled, combos: combos)
        if hasSharedKeys {
            self.combos = Self.defaults
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(Dictionary(uniqueKeysWithValues: combos.map { ($0.key.rawValue, $0.value) }), forKey: .combos)
    }
}
