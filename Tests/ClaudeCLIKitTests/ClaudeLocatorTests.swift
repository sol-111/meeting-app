import ClaudeCLIDomain
@testable import ClaudeCLIKit
import Foundation
import Testing

@Suite struct ClaudeLocatorTests {
    @Test func シェルの出力から印で挟んだPATHを取る() {
        let m = ClaudeLocator.marker
        #expect(ClaudeLocator.extractPATH(fromShellOutput: "welcome!\n\(m)/a:/b\(m)") == "/a:/b")
        #expect(ClaudeLocator.extractPATH(fromShellOutput: "no marker") == nil)
    }

    @Test func 既定のディレクトリを後ろに足し重複は除く() {
        let merged = ClaudeLocator.mergePATH("/opt/homebrew/bin:/x", home: "/h")
        let dirs = merged.split(separator: ":").map(String.init)
        #expect(dirs.first == "/opt/homebrew/bin")
        #expect(dirs.contains("/h/.local/bin"))
        #expect(dirs.filter { $0 == "/opt/homebrew/bin" }.count == 1)
    }

    @Test func PATHのどこかにあるclaudeを使う() throws {
        let resolved = try ClaudeLocator.resolve(
            environment: ["PATH": "/usr/bin"], home: "/h",
            fileExists: { $0 == "/h/.local/bin/claude" },
            loginShellPATH: { "/usr/bin:/bin" }
        )
        #expect(resolved.claudePath == "/h/.local/bin/claude")
        #expect(resolved.environment["PATH"]?.hasPrefix("/usr/bin:/bin") == true)
    }

    @Test func 見つからなければ投げる() {
        #expect(throws: (any Error).self) {
            try ClaudeLocator.resolve(environment: [:], home: "/h", fileExists: { _ in false }, loginShellPATH: { nil })
        }
    }
}
