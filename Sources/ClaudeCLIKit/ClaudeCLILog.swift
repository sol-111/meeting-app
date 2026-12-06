import os

/// ClaudeCLIKit の既定のログ。ホストは自分の subsystem の Logger を渡して置き換える
public enum ClaudeCLILog {
    public static let subsystem = "ClaudeCLIKit"

    public static func logger(_ category: String) -> Logger {
        // ClaudeCLIKit は HQ を知らない（AppLogging に依存しない）ので、既定の Logger だけはここで作る。HQ は AppLog の Logger を渡す
        // swiftlint:disable:next os_logger_direct
        Logger(subsystem: subsystem, category: category)
    }
}
