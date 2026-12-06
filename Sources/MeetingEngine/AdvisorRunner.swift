import AppLogging
import ClaudeCLIDomain
import ClaudeCLIKit
import Foundation
import MeetingDomain
import Synchronization

/// 段の起動。`AdvisorLaunch` の内容で claude を起動し、プロンプトを標準入力に書いて閉じ、標準出力の行を流す。
/// 流れを捨てるとプロセスを止める。テストでは差し替える（本物の claude を呼ばない）
public typealias AdvisorProcess = @Sendable (_ launch: AdvisorLaunch, _ prompt: String) -> AsyncThrowingStream<Data, any Error>

/// 段の 1 回の結果
public struct AdvisorRun: Equatable, Sendable {
    public var text: String
    public var costUSD: Double
    /// 読んだ記録（Read・Grep・Glob の対象）
    public var reads: [AdvisorContextRecord]

    public init(text: String, costUSD: Double, reads: [AdvisorContextRecord] = []) {
        self.text = text
        self.costUSD = costUSD
        self.reads = reads
    }
}

public enum AdvisorOutcome: Equatable, Sendable {
    case success(AdvisorRun)
    case failure(AdvisorFailure, costUSD: Double)
}

/// 標準出力の行を順に読む（純粋。テストでフィクスチャの行を流す）。
/// init のイベントで道具と MCP のサーバの一覧を確かめるまでは、応答も結果も受け取らない（init が来ない・一覧が無いのは失敗）
public struct AdvisorStreamParser: Sendable {
    public enum Step: Equatable, Sendable {
        /// 読み続ける
        case next
        /// 終わった（init の確認に通らなかったときも、ここで止める）
        case done(AdvisorOutcome)
    }

    /// init の行の読み
    enum InitLine: Equatable {
        /// init ではない
        case other
        /// 道具か MCP のサーバの一覧が無い（確かめられない）
        case incomplete
        case checked(AdvisorInitCheck.Verdict)
    }

    let stage: AdvisorStage
    let now: @Sendable () -> Date
    private(set) var reads: [AdvisorContextRecord] = []
    /// init を確かめ終えたか
    private(set) var verified = false

    static let contextTools: Set<String> = Set([AdvisorTool.read, .grep, .glob].map(\.rawValue))

    public init(stage: AdvisorStage, now: @escaping @Sendable () -> Date = Date.init) {
        self.stage = stage
        self.now = now
    }

    public mutating func consume(_ line: Data) -> Step {
        switch Self.initLine(line, stage: stage) {
        case .incomplete:
            return .done(.failure(.initUnverified, costUSD: 0))
        case let .checked(.disallowed(names)):
            return .done(.failure(.disallowedTools(names), costUSD: 0))
        case .checked(.allowed):
            verified = true
            return .next
        case .other:
            break
        }
        for event in EventDecoder.decode(line).events {
            switch event {
            case let .turnFinished(result) where !verified:
                return .done(.failure(.initUnverified, costUSD: result.costUSD ?? 0))
            case .assistantText, .textDelta, .toolUse, .toolResult, .approvalRequested:
                guard verified else { return .done(.failure(.initUnverified, costUSD: 0)) }
                if case let .toolUse(use) = event, Self.contextTools.contains(use.name) {
                    reads.append(AdvisorContextRecord(at: now(), tool: use.name, target: use.summary))
                }
            case let .turnFinished(result):
                let cost = result.costUSD ?? 0
                if result.isError { return .done(.failure(AdvisorFailure.from(subtype: result.subtype), costUSD: cost)) }
                return .done(.success(AdvisorRun(text: result.text, costUSD: cost, reads: reads)))
            default:
                continue
            }
        }
        return .next
    }

    /// init のイベントなら、道具と MCP のサーバの一覧で確かめる。どちらかのキーが無ければ確かめられない
    static func initLine(_ line: Data, stage: AdvisorStage) -> InitLine {
        struct Server: Decodable { var name: String }
        struct Init: Decodable {
            var type: String
            var subtype: String?
            var tools: [String]?
            var mcp_servers: [Server]?
        }
        guard let event = try? JSONDecoder().decode(Init.self, from: line), event.type == "system", event.subtype == "init" else { return .other }
        guard let tools = event.tools, let servers = event.mcp_servers else { return .incomplete }
        return .checked(AdvisorInitCheck.check(tools: tools, mcpServers: servers.map(\.name), stage: stage))
    }
}

public enum AdvisorRunner {
    private static let log = AppLog.logger("AdvisorRunner")

    /// 1 回動かす。段の時間の上限（`timeout`。既定は段の対応表の値）を過ぎたら流れを捨てて（プロセスを止めて）`.timeout` で失敗にする。
    /// 取り消されたら `CancellationError` を投げる（失敗として扱わない）
    public static func run(
        stage: AdvisorStage,
        launch: AdvisorLaunch,
        prompt: String,
        process: @escaping AdvisorProcess,
        timeout: Duration? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) async throws -> AdvisorOutcome {
        let limit = timeout ?? .seconds(stage.spec.timeoutSeconds)
        return try await withThrowingTaskGroup(of: AdvisorOutcome.self) { group in
            group.addTask { try await read(stage: stage, launch: launch, prompt: prompt, process: process, now: now) }
            group.addTask {
                try await Task.sleep(for: limit)
                log.error("段が時間の上限を過ぎたので止めました: \(stage.rawValue, privacy: .public)")
                // 途中で止めた段の費用は分からないので、その段の上限額を使ったとみなす（1 会議の上限が遅れて効かないように）
                return .failure(.timeout, costUSD: stage.spec.maxBudgetUSD)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    private static func read(stage: AdvisorStage, launch: AdvisorLaunch, prompt: String, process: AdvisorProcess, now: @escaping @Sendable () -> Date) async throws -> AdvisorOutcome {
        var parser = AdvisorStreamParser(stage: stage, now: now)
        do {
            for try await line in process(launch, prompt) {
                try Task.checkCancellation()
                if case let .done(outcome) = parser.consume(line) {
                    if case let .failure(failure, _) = outcome { log.error("段が失敗しました: \(stage.rawValue, privacy: .public) \(String(describing: failure), privacy: .public)") }
                    return outcome
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            log.error("段を起動できません: \(stage.rawValue, privacy: .public) \(String(describing: type(of: error)), privacy: .public)")
            return .failure(.launch, costUSD: 0)
        }
        try Task.checkCancellation()
        log.error("段が結果を返さずに終わりました: \(stage.rawValue, privacy: .public)")
        return .failure(.launch, costUSD: 0)
    }

    /// 子が先に終わった後の書き込みでアプリごと落ちないように、SIGPIPE を無視する（プロセスに 1 回だけ）
    static let ignoreBrokenPipe: Void = {
        signal(SIGPIPE, SIG_IGN)
    }()

    /// 本物の claude を起動する。標準エラーは読まずに捨てる（会議の本文が混ざりうるのでログに書かない）
    public static let liveProcess: AdvisorProcess = { launch, prompt in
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
        let box = ProcessBox(process)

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
            try input.write(contentsOf: Data(prompt.utf8))
            try input.close()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            continuation.finish(throwing: error)
        }
        return stream
    }
}

/// 起動したプロセスを、流れの終わり（別のスレッド）から止めるための入れ物
private final class ProcessBox: Sendable {
    private let process: Mutex<Process?>

    init(_ process: sending Process) {
        self.process = Mutex(process)
    }

    func run() throws {
        try process.withLock { p in try p?.run() }
    }

    func stop() {
        process.withLock { p in
            if let running = p, running.isRunning { running.terminate() }
            p = nil
        }
    }
}
