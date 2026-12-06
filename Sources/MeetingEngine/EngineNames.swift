import Foundation

/// 会議のエンジンが付ける名前（処理の列・音声の機器・一時フォルダ）。アプリの名前は書き込まず、動いているアプリの識別子から作る
/// （エンジンは HQ を知らない。docs/decisions/2026-11-16_claude-cli-kit.md の 5f）
enum EngineNames {
    /// 識別子が取れないとき（テスト・CLI）の名前
    static let fallback = "MeetingEngine"

    /// 処理の列の名前（「<識別子>.meeting.<名前>」）
    static func queue(_ name: String, bundleID: String? = Bundle.main.bundleIdentifier) -> String {
        "\(nonEmpty(bundleID) ?? fallback).meeting.\(name)"
    }

    /// 音声の機器（タップ・まとめた機器）の名前（「<アプリの名前> <名前>」）
    static func device(_ name: String, appName: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) -> String {
        "\(nonEmpty(appName) ?? fallback) \(name)"
    }

    /// 一時フォルダの名前（「meeting-<名前>-<UUID>」）
    static func temporaryDirectory(_ name: String, id: UUID = UUID()) -> String {
        "meeting-\(name)-\(id.uuidString)"
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
