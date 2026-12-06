import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingClientLive
import MeetingDomain

// 会議の口の本物。置き場は ~/Library/Application Support/bakupu-hq の Meetings・Models
// （HQ と分ける前からの置き場。録った会議とダウンロードしたモデルをそのまま使うため、名前は変えない）。
// 依存を組み立てるのはアプリだけ（docs/decisions/2026-11-16_claude-cli-kit.md の 5f）
extension MeetingClient: DependencyKey {
    /// 本体（録音・認識・② の待ち行列）は 1 つだけ作る
    public static let liveValue: MeetingClient = .live(paths: .live())
}

extension MeetingPaths {
    /// アプリの置き場（`~/Library/Application Support/bakupu-hq/`）の Meetings と Models
    static func live(home: String = NSHomeDirectory()) -> MeetingPaths {
        let root = URL(fileURLWithPath: home).appending(path: "Library/Application Support/bakupu-hq", directoryHint: .isDirectory)
        return MeetingPaths(
            meetings: root.appending(path: "Meetings", directoryHint: .isDirectory),
            models: root.appending(path: "Models", directoryHint: .isDirectory)
        )
    }
}
