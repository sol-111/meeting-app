import Foundation

/// ② を作っている間、App Nap とアイドルのスリープを止める（docs/decisions/2026-12-04_meeting-recording-safety.md）
enum BackgroundActivity {
    static func during<T>(_ reason: String, isolation: isolated (any Actor)? = #isolation, _ work: () async -> T) async -> T {
        let token = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
        defer { ProcessInfo.processInfo.endActivity(token) }
        return await work()
    }
}
