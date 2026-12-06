import Foundation

/// Claude を起こす段（会議ごとの Ask と、押したときだけ探す誤りの候補）
public enum AdvisorStage: String, Codable, CaseIterable, Sendable {
    case chat
    case liveChat
    case glossaryCandidates

    public var spec: AdvisorStageSpec {
        switch self {
        case .chat: AdvisorStageSpec(model: .opus, tools: [], maxBudgetUSD: 10, timeoutSeconds: 300, outputSchema: AdvisorOutputSchema.chatMeeting)
        case .liveChat: AdvisorStageSpec(model: .opus, tools: [], maxBudgetUSD: 10, timeoutSeconds: 120, outputSchema: AdvisorOutputSchema.chatMeeting)
        case .glossaryCandidates: AdvisorStageSpec(model: .haiku, tools: [], maxBudgetUSD: 1, timeoutSeconds: 180, outputSchema: GlossaryCandidates.schema)
        }
    }
}

public enum AdvisorModel: String, Sendable, CaseIterable {
    case haiku
    case sonnet
    case opus
}

public enum AdvisorEffort: String, Sendable, CaseIterable {
    case low
    case medium
    case high
    case xhigh
    case max
}

public enum AdvisorTool: String, Sendable, CaseIterable {
    case webSearch = "WebSearch"
    case read = "Read"
    case grep = "Grep"
    case glob = "Glob"
}

public struct AdvisorStageSpec: Sendable, Equatable {
    public var model: AdvisorModel
    public var tools: [AdvisorTool]
    public var maxBudgetUSD: Double
    public var timeoutSeconds: Double
    public var effort: AdvisorEffort? = nil
    public var outputSchema: String? = nil
}

public enum AdvisorOutputSchema {
    public static let tool = "StructuredOutput"

    public static let chatMeeting = #"{"type":"object","properties":{"answer":{"type":"string"},"refs":{"type":"array","maxItems":5,"items":{"type":"integer"}}},"required":["answer","refs"],"additionalProperties":false}"#
}

public enum AdvisorFlag: String, Sendable, CaseIterable {
    case print = "-p"
    case outputFormat = "--output-format"
    case verbose = "--verbose"
    case strictMCPConfig = "--strict-mcp-config"
    case settingSources = "--setting-sources"
    case restricted = "--restricted"
    case permissionPrompts = "--permission-prompts"
    case noSessionPersistence = "--no-session-persistence"
    case tools = "--tools"
    case model = "--model"
    case maxBudgetUSD = "--max-budget-usd"
    case effort = "--effort"
    case jsonSchema = "--json-schema"
}

public struct AdvisorLaunch: Equatable, Sendable {
    public var executableURL: URL
    public var arguments: [String]
    public var workingDirectory: URL
    public var environment: [String: String]

    public static let outputFormat = "stream-json"
    public static let settingSources = ""
    public static let permissionPrompts = "none"

    static let parentEnvironmentKeys: Set<String> = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"]
    static let pluginDirsKey = "CLAUDE_CODE_PLUGIN_DIRS"
    static let disableAutoMemory = (key: "CLAUDE_CODE_DISABLE_AUTO_MEMORY", value: "1")

    public static func make(
        stage: AdvisorStage,
        claudePath: String,
        homeDirectory: String,
        emptyDirectory: URL,
        environment: [String: String],
        outputSchema: String? = nil
    ) -> AdvisorLaunch {
        var spec = stage.spec
        if let outputSchema { spec.outputSchema = outputSchema }
        return AdvisorLaunch(
            executableURL: URL(fileURLWithPath: expandTilde(claudePath, home: homeDirectory)),
            arguments: arguments(spec),
            workingDirectory: emptyDirectory,
            environment: childEnvironment(environment)
        )
    }

    static func arguments(_ spec: AdvisorStageSpec) -> [String] {
        [
            AdvisorFlag.print.rawValue,
            AdvisorFlag.outputFormat.rawValue, outputFormat,
            AdvisorFlag.verbose.rawValue,
            AdvisorFlag.strictMCPConfig.rawValue,
            AdvisorFlag.settingSources.rawValue, settingSources,
            AdvisorFlag.restricted.rawValue,
            AdvisorFlag.permissionPrompts.rawValue, permissionPrompts,
            AdvisorFlag.noSessionPersistence.rawValue,
            AdvisorFlag.tools.rawValue, spec.tools.map(\.rawValue).joined(separator: ","),
            AdvisorFlag.model.rawValue, spec.model.rawValue,
            AdvisorFlag.maxBudgetUSD.rawValue, String(spec.maxBudgetUSD),
        ] + (spec.effort.map { [AdvisorFlag.effort.rawValue, $0.rawValue] } ?? [])
            + (spec.outputSchema.map { [AdvisorFlag.jsonSchema.rawValue, $0] } ?? [])
    }

    static func childEnvironment(_ env: [String: String]) -> [String: String] {
        var result = env.filter { !parentEnvironmentKeys.contains($0.key) && $0.key != pluginDirsKey }
        result[disableAutoMemory.key] = disableAutoMemory.value
        return result
    }

    static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }
}

public enum AdvisorInitCheck {
    public enum Verdict: Equatable, Sendable {
        case allowed
        case disallowed([String])
    }

    public static func check(tools: [String], mcpServers: [String] = [], stage: AdvisorStage) -> Verdict {
        let allowed = Set(stage.spec.tools.map(\.rawValue) + (stage.spec.outputSchema == nil ? [] : [AdvisorOutputSchema.tool]))
        let extra = tools.filter { !allowed.contains($0) } + mcpServers.map { "mcp:" + $0 }
        return extra.isEmpty ? .allowed : .disallowed(extra)
    }
}
