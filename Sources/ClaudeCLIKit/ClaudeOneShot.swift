import ClaudeCLIDomain
import Foundation
import os
import Synchronization

/// 道具を絞って claude を 1 回だけ呼ぶ（会話を続けない）。設定・MCP・承認・自動メモリ・自作の mod を読まず、
/// 指示は標準入力で渡す（引数の一覧に出さない）。会議の助言の `AdvisorLaunch` と同じ隔離（docs/decisions/2026-11-23_shelf-app.md）
public struct OneShotSpec: Equatable, Sendable {
    /// `--model` に渡す名前（`haiku` など）
    public var model: String
    /// 許す道具（`--tools`）。空なら道具なし
    public var tools: [String]
    public var maxBudgetUSD: Double
    public var timeout: Duration

    public init(model: String, tools: [String] = [], maxBudgetUSD: Double, timeout: Duration) {
        self.model = model
        self.tools = tools
        self.maxBudgetUSD = maxBudgetUSD
        self.timeout = timeout
    }
}

public enum OneShotLaunch {
    /// 自作の mod を載せない
    static let pluginDirsKey = "CLAUDE_CODE_PLUGIN_DIRS"
    /// 付けないと `--no-session-persistence` でも自動メモリの置き場ができる
    static let disableAutoMemory = (key: "CLAUDE_CODE_DISABLE_AUTO_MEMORY", value: "1")

    public static func make(spec: OneShotSpec, claudePath: String, homeDirectory: String, directory: URL, environment: [String: String]) -> ClaudeLaunch {
        ClaudeLaunch(
            executableURL: URL(fileURLWithPath: ClaudeLaunch.expandTilde(claudePath, home: homeDirectory)),
            arguments: arguments(spec),
            workingDirectory: directory,
            environment: childEnvironment(environment)
        )
    }

    public static func arguments(_ spec: OneShotSpec) -> [String] {
        [
            "-p",
            "--output-format", "stream-json",
            "--verbose",
            "--strict-mcp-config",
            "--setting-sources", "",
            "--restricted",
            "--permission-prompts", "none",
            "--no-session-persistence",
            "--tools", spec.tools.joined(separator: ","),
            "--model", spec.model,
            "--max-budget-usd", String(spec.maxBudgetUSD),
        ]
    }

    public static func childEnvironment(_ env: [String: String]) -> [String: String] {
        var result = ClaudeLaunch.childEnvironment(env).filter { $0.key != pluginDirsKey }
        result[disableAutoMemory.key] = disableAutoMemory.value
        return result
    }
}

public enum OneShotFailure: Equatable, Sendable {
    /// init のイベントが来ない・道具の一覧が無い
    case initUnverified
    /// 許していない道具か MCP のサーバが載っていた（名前。MCP は `mcp:` を前に付ける）
    case disallowedTools([String])
    /// 結果がエラー（`error_max_budget_usd` など）
    case result(String)
    case timeout
    /// 起動できない・結果を返さずに終わった
    case launch

    public var message: String {
        switch self {
        case .initUnverified: "claude の起動を確かめられませんでした"
        case let .disallowedTools(names): "claude に許していない道具が載っていました（\(names.joined(separator: "、"))）"
        case let .result(subtype): "claude がエラーで終わりました（\(subtype)）"
        case .timeout: "claude が時間内に答えませんでした"
        case .launch: "claude を起動できませんでした"
        }
    }
}

public enum OneShotOutcome: Equatable, Sendable {
    case success(text: String, costUSD: Double)
    case failure(OneShotFailure, costUSD: Double)
}

/// 標準出力の行を順に読む（純粋）。init で道具と MCP を確かめるまでは、応答も結果も受け取らない
public struct OneShotParser: Sendable {
    public enum Step: Equatable, Sendable {
        case next
        case done(OneShotOutcome)
    }

    let allowedTools: Set<String>
    private(set) var verified = false

    public init(allowedTools: [String]) {
        self.allowedTools = Set(allowedTools)
    }

    /// 道具の一覧が許したものだけで、MCP のサーバが 1 つも無いか
    public static func disallowed(tools: [String], mcpServers: [String], allowed: Set<String>) -> [String] {
        tools.filter { !allowed.contains($0) } + mcpServers.map { "mcp:" + $0 }
    }

    public mutating func consume(_ line: Data) -> Step {
        struct Server: Decodable { var name: String }
        struct Init: Decodable {
            var type: String
            var subtype: String?
            var tools: [String]?
            var mcp_servers: [Server]?
        }
        if let event = try? JSONDecoder().decode(Init.self, from: line), event.type == "system", event.subtype == "init" {
            guard let tools = event.tools, let servers = event.mcp_servers else { return .done(.failure(.initUnverified, costUSD: 0)) }
            let extra = Self.disallowed(tools: tools, mcpServers: servers.map(\.name), allowed: allowedTools)
            guard extra.isEmpty else { return .done(.failure(.disallowedTools(extra), costUSD: 0)) }
            verified = true
            return .next
        }
        for event in EventDecoder.decode(line).events {
            switch event {
            case .assistantText, .textDelta, .toolUse, .toolResult, .approvalRequested:
                guard verified else { return .done(.failure(.initUnverified, costUSD: 0)) }
            case let .turnFinished(result):
                let cost = result.costUSD ?? 0
                guard verified else { return .done(.failure(.initUnverified, costUSD: cost)) }
                if result.isError { return .done(.failure(.result(result.subtype ?? "error"), costUSD: cost)) }
                return .done(.success(text: result.text, costUSD: cost))
            default:
                continue
            }
        }
        return .next
    }
}

/// 起動して指示を標準入力に書き、標準出力の行を流す。流れを捨てるとプロセスを止める。テストでは差し替える
public typealias OneShotProcess = @Sendable (_ launch: ClaudeLaunch, _ prompt: String) -> AsyncThrowingStream<Data, any Error>

public enum ClaudeOneShot {
    /// 1 回動かす。時間の上限を過ぎたら止めて `.timeout`。取り消されたら `CancellationError` を投げる
    public static func run(
        spec: OneShotSpec,
        launch: ClaudeLaunch,
        prompt: String,
        process: @escaping OneShotProcess = liveProcess,
        logger: Logger = ClaudeCLILog.logger("ClaudeOneShot")
    ) async throws -> OneShotOutcome {
        try await withThrowingTaskGroup(of: OneShotOutcome.self) { group in
            group.addTask {
                var parser = OneShotParser(allowedTools: spec.tools)
                do {
                    for try await line in process(launch, prompt) {
                        try Task.checkCancellation()
                        if case let .done(outcome) = parser.consume(line) { return outcome }
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    logger.error("起動できません: \(String(describing: type(of: error)), privacy: .public)")
                    return .failure(.launch, costUSD: 0)
                }
                try Task.checkCancellation()
                return .failure(.launch, costUSD: 0)
            }
            group.addTask {
                try await Task.sleep(for: spec.timeout)
                logger.error("時間の上限を過ぎたので止めました")
                return .failure(.timeout, costUSD: spec.maxBudgetUSD)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            if case let .failure(failure, _) = first { logger.error("失敗しました: \(failure.message, privacy: .public)") }
            return first
        }
    }

    /// 子が先に終わった後の書き込みでアプリごと落ちないように、SIGPIPE を無視する（プロセスに 1 回だけ）
    static let ignoreBrokenPipe: Void = {
        signal(SIGPIPE, SIG_IGN)
    }()

    /// 本物の claude を起動する。標準エラーは読まずに捨てる（渡した中身が混ざりうるのでログに書かない）
    public static let liveProcess: OneShotProcess = { launch, prompt in
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
        let process = Process()
        process.executableURL = launch.executableURL
        process.arguments = launch.arguments
        process.currentDirectoryURL = launch.workingDirectory
        process.environment = launch.environment
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let box = OneShotProcessBox(process)

        let splitter = Mutex(NDJSONSplitter())
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                if let rest = splitter.withLock({ $0.flush() }) { continuation.yield(rest) }
                continuation.finish()
                return
            }
            for line in splitter.withLock({ $0.append(chunk) }) { continuation.yield(line) }
        }
        continuation.onTermination = { _ in box.stop() }
        _ = ignoreBrokenPipe
        do {
            try box.run()
            let input = stdin.fileHandleForWriting
            let data = Data(prompt.utf8)
            // パイプへの書き込みは塞がりうる同期の口なので、協調スレッドを使わず別のスレッドで行う（claude が読まずに止まっても、流れを先に返して時間切れで止められる）
            // swiftlint:disable:next dispatch_queue
            DispatchQueue.global(qos: .utility).async {
                do {
                    try input.write(contentsOf: data)
                    try input.close()
                } catch {
                    continuation.finish(throwing: error)
                    box.stop()
                }
            }
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            continuation.finish(throwing: error)
        }
        return stream
    }
}

/// 起動したプロセスを、流れの終わり（別のスレッド）から止めるための入れ物。
/// SIGTERM で `killGrace` のうちに終わらなければ SIGKILL を送る（固まった claude を残さない）
final class OneShotProcessBox: Sendable {
    static let killGrace: Duration = .seconds(3)
    private let process: Mutex<Process?>
    private let grace: Duration

    init(_ process: sending Process, grace: Duration = OneShotProcessBox.killGrace) {
        self.process = Mutex(process)
        self.grace = grace
    }

    var isRunning: Bool {
        process.withLock { $0?.isRunning ?? false }
    }

    func run() throws {
        try process.withLock { p in try p?.run() }
    }

    func stop() {
        let terminated = process.withLock { p -> Bool in
            guard let running = p, running.isRunning else { return false }
            running.terminate()
            return true
        }
        guard terminated else { return }
        let grace = grace
        Task { [self] in
            do {
                try await Task.sleep(for: grace)
            } catch {
                return
            }
            killIfRunning()
        }
    }

    private func killIfRunning() {
        process.withLock { p in
            guard let running = p, running.isRunning else { return }
            ClaudeCLILog.logger("ClaudeOneShot").warning("SIGTERM でも終わらないので SIGKILL を送ります pid=\(running.processIdentifier)")
            kill(running.processIdentifier, SIGKILL)
        }
    }
}
