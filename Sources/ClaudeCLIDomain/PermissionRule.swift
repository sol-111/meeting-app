import Foundation

/// 権限の規則 1 つ（`Bash(git push:*)` や `WebFetch`）。設定 JSON の allow / ask / deny と、承認の応答の `updatedPermissions` で使う形
public struct PermissionRule: Codable, Hashable, Sendable {
    public var toolName: String
    /// 括弧の中身。nil ならツール全体
    public var ruleContent: String?

    public init(toolName: String, ruleContent: String? = nil) {
        self.toolName = toolName
        self.ruleContent = ruleContent
    }

    /// 設定 JSON に書く文字列
    public var text: String {
        guard let ruleContent, !ruleContent.isEmpty else { return toolName }
        return "\(toolName)(\(ruleContent))"
    }

    /// 設定 JSON の文字列を読む。括弧が閉じていなければ nil
    public init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let open = trimmed.firstIndex(of: "(") else {
            guard !trimmed.isEmpty else { return nil }
            self.init(toolName: trimmed)
            return
        }
        guard trimmed.hasSuffix(")") else { return nil }
        let name = String(trimmed[..<open])
        let content = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
        guard !name.isEmpty else { return nil }
        self.init(toolName: name, ruleContent: content.isEmpty ? nil : content)
    }
}
