import OSLog

/// アプリ全体のログ。どのモジュールからも使う。
/// カテゴリはモジュール名にする（Console.app で `subsystem:com.muramoto-co.bakupu-hq` で絞れる）。
/// 補間の値は既定の private のままにし、`privacy: .public` は機微でないと確かめた値にだけ付ける。
public enum AppLog {
    public static let subsystem = "com.muramoto-co.bakupu-hq"

    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}
