import Foundation

/// 段の応答を読めないとき
public enum AdvisorReply {
    public enum Failure: Error, Equatable, Sendable {
        /// JSON が見つからない・形が違う
        case unreadable
    }
}

/// 段の失敗の種類（CLI の結果の `subtype`・`is_error` から分ける。文面は画面の側が持つ）
public enum AdvisorFailure: Equatable, Sendable, Codable {
    /// 1 回の上限額に達した
    case budget
    /// ターンの上限に達した
    case maxTurns
    /// 実行中のエラー（API の失敗など）
    case execution
    /// 起動できない・途中で終わった
    case launch
    /// init の道具・MCP が許した範囲の外だった（止めた）。並びは許していないもの
    case disallowedTools([String])
    /// 応答を読めない
    case unreadableReply
    /// init のイベントが来ない・道具か MCP のサーバの一覧が無いまま、応答や結果が来た（止めた）
    case initUnverified
    /// 段の時間の上限を過ぎた（止めた）
    case timeout

    /// `result` の subtype から分ける
    public static func from(subtype: String?) -> AdvisorFailure {
        switch subtype {
        case "error_max_budget_usd": .budget
        case "error_max_turns": .maxTurns
        default: .execution
        }
    }
}

/// 段が読んだ記録（`advisor-context.jsonl` の 1 行。Read・Grep・Glob の対象）
public struct AdvisorContextRecord: Codable, Equatable, Sendable {
    public var at: Date
    /// 道具の名前（Read・Grep・Glob）
    public var tool: String
    /// 対象（パス・パターン）
    public var target: String

    public init(at: Date, tool: String, target: String) {
        self.at = at
        self.tool = tool
        self.target = target
    }
}

/// JSON Lines の 1 行（時刻は ISO 8601。キーの順を固定）
public enum JSONLine {
    public static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
