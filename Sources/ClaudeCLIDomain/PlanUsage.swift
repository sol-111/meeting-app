import Foundation

/// プランの使用量（`rate_limit_event` の `unifiedWindows`）。サブスクで実際に効く制約は、費用より枠の消費
public struct PlanUsage: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        /// 0〜1
        public var utilization: Double
        public var resetsAt: Date?

        public init(utilization: Double, resetsAt: Date? = nil) {
            self.utilization = min(max(utilization, 0), 1)
            self.resetsAt = resetsAt
        }

        public var percent: Int { Int((utilization * 100).rounded()) }
    }

    public var fiveHour: Window?
    public var sevenDay: Window?
    /// `allowed` / `allowed_warning` / `rejected` など
    public var status: String?

    public init(fiveHour: Window?, sevenDay: Window?, status: String? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.status = status
    }
}

/// 裏で動いているもの（`background_tasks_changed`。変わるたびに全体が届く）
public struct BackgroundJob: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case shell
        case agent
        case other
    }

    public var kind: Kind
    public var label: String

    public init(kind: Kind, label: String) {
        self.kind = kind
        self.label = label
    }

    public init(taskType: String, description: String) {
        switch taskType {
        case "local_bash": kind = .shell
        case "local_agent": kind = .agent
        default: kind = .other
        }
        let text = description.isEmpty ? taskType : description
        label = String(text.prefix(120))
    }
}
