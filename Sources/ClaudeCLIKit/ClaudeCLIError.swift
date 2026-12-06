import Foundation

/// ClaudeCLIKit の失敗。画面に出せる文言（userMessage）と、調べるための詳細（detail）を持つ。
/// `errorDescription` は「文言（詳細）」の形（ホストがそのまま画面に出せる）
public struct ClaudeCLIError: Error, Equatable, Sendable, LocalizedError {
    public var userMessage: String
    public var detail: String?

    public init(_ userMessage: String, detail: String? = nil) {
        self.userMessage = userMessage
        self.detail = detail
    }

    public var errorDescription: String? {
        if let detail { return "\(userMessage)（\(detail)）" }
        return userMessage
    }
}
