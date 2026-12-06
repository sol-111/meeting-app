import ClaudeCLIDomain
import Foundation
import os

/// Finder から起動したアプリはログインシェルの PATH を持たない。
/// `claude` 本体と、子が使う git / gh / node を見つけるため、ログインシェルから PATH をもらう。
public enum ClaudeLocator {
    public struct Resolved: Equatable, Sendable {
        public var claudePath: String
        public var environment: [String: String]

        public init(claudePath: String, environment: [String: String]) {
            self.claudePath = claudePath
            self.environment = environment
        }
    }

    static let fallbackDirectories = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    static let marker = "__CLAUDE_CLI_KIT_PATH__"

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory(),
        fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        loginShellPATH: (() -> String?)? = nil,
        logger: Logger = ClaudeCLILog.logger("ClaudeLocator")
    ) throws -> Resolved {
        // 渡されなければ、ログインシェルに聞く（テストは決まった値を渡す）
        let shellPATH = loginShellPATH.map { $0() } ?? readLoginShellPATH(logger: logger)
        if shellPATH == nil { logger.warning("ログインシェルの PATH を取れなかったので既定のディレクトリで探す") }
        let path = mergePATH(shellPATH ?? environment["PATH"] ?? "", home: home)
        var env = environment
        env["PATH"] = path

        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/claude"
            if fileExists(candidate) { return Resolved(claudePath: candidate, environment: env) }
        }
        throw ClaudeCLIError("claude が見つかりません", detail: "PATH=\(path)")
    }

    /// シェルの PATH の後ろに既定のディレクトリを足す（重複は除く）
    static func mergePATH(_ shellPATH: String, home: String) -> String {
        var seen = Set<String>()
        let dirs = shellPATH.split(separator: ":").map(String.init)
            + fallbackDirectories.map { ClaudeLaunch.expandTilde($0, home: home) }
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    /// `zsh -lic` の出力から印で挟んだ PATH を取り出す（.zshrc が何か表示しても混ざらないように）
    static func extractPATH(fromShellOutput output: String) -> String? {
        let parts = output.components(separatedBy: marker)
        guard parts.count >= 3 else { return nil }
        let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public static func readLoginShellPATH(logger: Logger = ClaudeCLILog.logger("ClaudeLocator")) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lic", "printf '\(marker)%s\(marker)' \"$PATH\""]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            logger.warning("login shell failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning {
            process.terminate()
            logger.warning("login shell timed out")
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        return extractPATH(fromShellOutput: String(decoding: data, as: UTF8.self))
    }
}
