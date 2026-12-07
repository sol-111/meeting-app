import Foundation
import TranscriptDomain

public enum MicrophoneChoice: String, Codable, Equatable, Sendable, CaseIterable {
    case auto
    case systemDefault
    case builtIn
}

public enum AudioTransport: String, Codable, Equatable, Sendable, CaseIterable {
    case builtIn
    case bluetooth
    case bluetoothLE
    case usb
    case aggregate
    case virtual
    case continuity
    case other

    public init(code: UInt32) {
        self = Self.codes[code] ?? .other
    }

    public var isBluetooth: Bool { self == .bluetooth || self == .bluetoothLE }

    static func fourCC(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    static let codes: [UInt32: AudioTransport] = [
        fourCC("bltn"): .builtIn,
        fourCC("blue"): .bluetooth,
        fourCC("blea"): .bluetoothLE,
        fourCC("usb "): .usb,
        fourCC("grup"): .aggregate,
        fourCC("virt"): .virtual,
        fourCC("ccwd"): .continuity,
        fourCC("ccwl"): .continuity,
    ]
}

public enum MicrophoneSelection {
    public enum Target: Equatable, Sendable {
        case systemDefault
        case builtIn
        case bluetoothOnly
    }

    public struct BuiltInInput: Equatable, Sendable {
        public var id: UInt32
        public var uid: String
        public var isInternalMicrophone: Bool

        public init(id: UInt32, uid: String, isInternalMicrophone: Bool) {
            self.id = id
            self.uid = uid
            self.isInternalMicrophone = isInternalMicrophone
        }
    }

    public static let hfpMaxSampleRate: Double = 16000

    public static func target(choice: MicrophoneChoice, defaultInput: AudioTransport?, builtInAvailable: Bool) -> Target {
        if choice == .systemDefault { return .systemDefault }
        let safe = isSafeDefault(defaultInput)
        if builtInAvailable, choice == .builtIn || !safe { return .builtIn }
        return safe ? .systemDefault : .bluetoothOnly
    }

    public static func isSafeDefault(_ transport: AudioTransport?) -> Bool {
        switch transport {
        case .builtIn, .usb, .continuity: true
        case .bluetooth, .bluetoothLE, .aggregate, .virtual, .other, nil: false
        }
    }

    public static func preferredBuiltIn(_ inputs: [BuiltInInput]) -> BuiltInInput? {
        inputs.min { ($0.isInternalMicrophone ? 0 : 1, $0.uid, $0.id) < ($1.isInternalMicrophone ? 0 : 1, $1.uid, $1.id) }
    }

    public static func isLikelyHFP(output: AudioTransport?, outputSampleRate: Double?) -> Bool {
        guard let output, output.isBluetooth, let rate = outputSampleRate, rate > 0 else { return false }
        return rate <= hfpMaxSampleRate
    }
}

public struct MicrophoneStatus: Equatable, Sendable {
    public var name: String
    public var transport: AudioTransport
    public var pinned: Bool
    public var headsetHFP: Bool

    public init(name: String, transport: AudioTransport, pinned: Bool, headsetHFP: Bool) {
        self.name = name
        self.transport = transport
        self.pinned = pinned
        self.headsetHFP = headsetHFP
    }
}

public struct MeetingPreferences: Codable, Equatable, Sendable {
    public var microphone: MicrophoneChoice
    public var language: MeetingLanguage
    public var translate: Bool
    public var detection: MeetingDetectionSettings
    public var hotkeys: HotkeySettings
    public var floatingWhileRecording: Bool
    /// 自分の名前（全部の会議で共通。空なら nil で「自分」と出す）
    public var selfName: String?

    public init(
        microphone: MicrophoneChoice = .auto, language: MeetingLanguage = .japanese, translate: Bool = false,
        detection: MeetingDetectionSettings = MeetingDetectionSettings(), hotkeys: HotkeySettings = HotkeySettings(), floatingWhileRecording: Bool = false,
        selfName: String? = nil
    ) {
        self.microphone = microphone
        self.language = language
        self.translate = translate
        self.detection = detection
        self.hotkeys = hotkeys
        self.floatingWhileRecording = floatingWhileRecording
        self.selfName = selfName.flatMap(SpeakerNames.normalize)
    }

    /// 前の版の設定にある議事録の型・整形・自分の名前と別名（`selfNames`）のキーは読まずに捨てる。今の自分の名前は `selfName`
    enum CodingKeys: String, CodingKey {
        case microphone, language, translate, detection, hotkeys, floatingWhileRecording, selfName
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        microphone = (try? c.decodeIfPresent(String.self, forKey: .microphone)).flatMap(MicrophoneChoice.init(rawValue:)) ?? .auto
        language = (try? c.decodeIfPresent(String.self, forKey: .language)).flatMap(MeetingLanguage.init(rawValue:)) ?? .japanese
        translate = (try? c.decodeIfPresent(Bool.self, forKey: .translate)) ?? false
        detection = (try? c.decodeIfPresent(MeetingDetectionSettings.self, forKey: .detection)) ?? MeetingDetectionSettings()
        hotkeys = (try? c.decodeIfPresent(HotkeySettings.self, forKey: .hotkeys)) ?? HotkeySettings()
        floatingWhileRecording = (try? c.decodeIfPresent(Bool.self, forKey: .floatingWhileRecording)) ?? false
        selfName = (try? c.decodeIfPresent(String.self, forKey: .selfName))?.flatMap(SpeakerNames.normalize)
    }

    public static func encode(_ preferences: Self) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(preferences)
    }

    public static func decode(_ data: Data) throws -> Self {
        try JSONDecoder().decode(Self.self, from: data)
    }
}
