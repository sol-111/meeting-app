import ClaudeCLIDomain
import Foundation
import os
import Synchronization

/// `claude -p` の 1 プロセス。標準入出力の NDJSON を EngineEvent の列に変え、承認の往復を受け持つ。
///
/// - 出力は `events` に流れ、プロセスが終わると `.exited` を流して閉じる（標準出力を読み切ってから閉じるので、最後の `result` を落とさない）
/// - アプリが落ちても標準入力のパイプが閉じるので、子は入力の終わりを見て自分で終わる
public final class ClaudeSession: Sendable {
    public let events: AsyncStream<EngineEvent>

    private struct State {
        var process: Process?
        var stdin: FileHandle?
        /// 承認待ちの request_id と元の入力（値が nil = 入力を読めなかった）
        var pendingInputs: [String: Data?] = [:]
        var requestCounter = 0
        /// 最初の init を見て MCP の状態を問い合わせたか（init はターンごとに来る）
        var askedMCPStatus = false
        /// 標準出力に最後に行が届いた時刻
        var lastOutputAt: Date?
    }

    private let launch: ClaudeLaunch
    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let state = Mutex(State())
    private let log: Logger
    /// SIGINT から SIGTERM までの猶予
    static let terminateGrace: Duration = .seconds(3)
    /// 終了後に出力を読み切るまで待つ上限。孫プロセスがパイプを継いでいると EOF が来ないため
    static let drainTimeout: Duration = .seconds(2)
    /// SIGKILL のあと終わるのを待つ上限
    static let killWait: Duration = .seconds(1)

    /// logger はホストのアプリのカテゴリを渡す（既定は subsystem `ClaudeCLIKit`）
    public init(launch: ClaudeLaunch, logger: Logger = ClaudeCLILog.logger("ClaudeSession")) {
        self.launch = launch
        self.log = logger
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
    }

    public func start() throws {
        // 子が先に終わった後の書き込みでアプリごと落ちないように（write は throw で返る）
        signal(SIGPIPE, SIG_IGN)

        let process = Process()
        process.executableURL = launch.executableURL
        process.arguments = launch.arguments
        process.currentDirectoryURL = launch.workingDirectory
        process.environment = launch.environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let exit = AsyncStream.makeStream(of: ExitStatus.self, bufferingPolicy: .bufferingNewest(1))
        process.terminationHandler = { p in
            exit.continuation.yield(ExitStatus(code: p.terminationStatus, bySignal: p.terminationReason == .uncaughtSignal))
            exit.continuation.finish()
        }

        do {
            try process.run()
        } catch {
            throw ClaudeCLIError("claude を起動できませんでした", detail: "\(launch.executableURL.path): \(error.localizedDescription)")
        }
        log.info("started pid=\(process.processIdentifier) cwd=\(self.launch.workingDirectory.path, privacy: .public)")

        state.withLock {
            $0.process = process
            $0.stdin = stdin.fileHandleForWriting
        }
        pump(stdout: stdout.fileHandleForReading, stderr: stderr.fileHandleForReading, exit: exit.stream)
        try write(ControlMessages.initialize(requestID: nextRequestID()))
    }

    public func send(_ text: String, images: [ImageAttachment] = []) throws {
        try write(ControlMessages.userMessage(text, images: images))
    }

    public func respond(to requestID: String, with decision: ApprovalDecision) throws {
        guard let input = state.withLock({ $0.pendingInputs[requestID] }) else {
            throw ClaudeCLIError("この承認要求はもう受け付けていません", detail: requestID)
        }
        // 書けたときだけ消す（失敗したら同じ要求にもう一度答えられる）
        try write(try ControlMessages.approvalResponse(requestID: requestID, decision: decision, originalInput: input))
        state.withLock { _ = $0.pendingInputs.removeValue(forKey: requestID) }
    }

    /// MCP サーバの状態を問い合わせる。答えは `.mcpStatus` で流れる
    public func requestMCPStatus() throws {
        try write(ControlMessages.mcpStatus(requestID: nextRequestID()))
    }

    public func setModel(_ model: String) throws {
        try write(ControlMessages.setModel(model, requestID: nextRequestID()))
    }

    public func setPermissionMode(_ mode: String) throws {
        try write(ControlMessages.setPermissionMode(mode, requestID: nextRequestID()))
    }

    /// 進行中のターンを止める（プロセスは残る）
    public func interrupt() throws {
        try write(ControlMessages.interrupt(requestID: nextRequestID()))
    }

    /// 入力を閉じて SIGINT、猶予のあと残っていれば SIGTERM
    public func terminate() {
        let (process, stdin) = state.withLock { s -> (Process?, FileHandle?) in
            defer { s.stdin = nil }
            return (s.process, s.stdin)
        }
        do {
            try stdin?.close()
        } catch {
            log.warning("stdin close failed: \(error.localizedDescription, privacy: .public)")
        }
        guard let process, process.isRunning else { return }
        process.interrupt()
        let pid = process.processIdentifier
        Task {
            try? await Task.sleep(for: Self.terminateGrace)
            if process.isRunning {
                log.warning("SIGINT で終わらないので SIGTERM pid=\(pid)")
                process.terminate()
            }
        }
    }

    /// 止めて、プロセスが終わるまで待つ（猶予 + 少し）。同じセッションを続きで起動する前に、前のプロセスと重ならないようにする
    public func terminateAndWait() async {
        terminate()
        let deadline = ContinuousClock.now + Self.terminateGrace + .milliseconds(500)
        while state.withLock({ $0.process?.isRunning ?? false }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        // SIGINT・SIGTERM で終わらない（固まった）プロセスは SIGKILL で止める。残すと --resume の新しいプロセスと同じセッションを二重に持つ
        guard let pid = state.withLock({ $0.process?.isRunning == true ? $0.process?.processIdentifier : nil }) else { return }
        log.warning("SIGTERM でも終わらないので SIGKILL を送ります")
        kill(pid, SIGKILL)
        let killDeadline = ContinuousClock.now + Self.killWait
        while state.withLock({ $0.process?.isRunning ?? false }), ContinuousClock.now < killDeadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// 標準出力・標準エラーを readabilityHandler で読む。
    ///
    /// `FileHandle.bytes` は使わない。Foundation は全ハンドルの読み取りを 1 本の直列キューで回すので、
    /// データの来ない標準エラーの read が標準出力の読み取りまで塞ぐ（2026-10-29 に実際に詰まった）。
    private func pump(stdout: FileHandle, stderr: FileHandle, exit: AsyncStream<ExitStatus>) {
        let stdoutDone = Self.read(stdout) { [self] line in handle(line: line) }
        let stderrDone = Self.read(stderr) { [continuation] line in
            continuation.yield(.stderr(String(decoding: line, as: UTF8.self)))
        }
        let continuation = self.continuation
        Task { [self] in
            var status = ExitStatus(code: -1, bySignal: false)
            for await s in exit { status = s }
            // 出力を読み切ってから終了を流す（最後の result を落とさない）。
            // ただし孫プロセスがパイプを継いでいると EOF が来ないので、上限を過ぎたら読むのをやめる
            let drained = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await _ in stdoutDone {}
                    for await _ in stderrDone {}
                    return true
                }
                group.addTask {
                    try? await Task.sleep(for: Self.drainTimeout)
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if !drained {
                log.warning("終了後も出力が閉じないので読むのをやめます（孫プロセスがパイプを持っている）")
                stdout.readabilityHandler = nil
                stderr.readabilityHandler = nil
            }
            log.info("exited code=\(status.code) signal=\(status.bySignal)")
            continuation.yield(.exited(status))
            continuation.finish()
            state.withLock {
                $0.process = nil
                $0.stdin = nil
                $0.pendingInputs.removeAll()
            }
        }
    }

    /// 1 行ずつ onLine に渡し、EOF で閉じる列を返す。readabilityHandler は同じハンドルについて直列に呼ばれる
    private static func read(_ handle: FileHandle, onLine: @escaping @Sendable (Data) -> Void) -> AsyncStream<Void> {
        let (done, finished) = AsyncStream.makeStream(of: Void.self)
        let splitter = Mutex(NDJSONSplitter())
        handle.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                if let rest = splitter.withLock({ $0.flush() }) { onLine(rest) }
                finished.finish()
                return
            }
            for line in splitter.withLock({ $0.append(chunk) }) { onLine(line) }
        }
        return done
    }

    /// 標準出力に最後に行が届いた時刻（読めない行・サブエージェントの行も数える）
    public var lastOutputAt: Date? { state.withLock { $0.lastOutputAt } }

    private func handle(line: Data) {
        state.withLock { $0.lastOutputAt = Date() }
        let decoded = EventDecoder.decode(line)
        if let pending = decoded.pendingApprovalInput {
            // 添字の代入だと nil が「消す」になるので updateValue で入れる
            state.withLock { _ = $0.pendingInputs.updateValue(pending.input, forKey: pending.requestID) }
        }
        for event in decoded.events {
            if case let .undecodable(text) = event {
                log.error("undecodable line: \(text, privacy: .public)")
            }
            continuation.yield(event)
            // init の時点で MCP の接続は済んでいる。会話ごとに 1 回だけ状態を問い合わせる
            if case .initialized = event, state.withLock({ s in defer { s.askedMCPStatus = true }; return !s.askedMCPStatus }) {
                do {
                    try requestMCPStatus()
                } catch {
                    log.warning("mcp_status failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func write(_ data: Data) throws {
        try state.withLock { s in
            guard let stdin = s.stdin else {
                throw ClaudeCLIError("claude はもう終了しています")
            }
            do {
                try stdin.write(contentsOf: data)
            } catch {
                throw ClaudeCLIError("claude への送信に失敗しました", detail: error.localizedDescription)
            }
        }
    }

    private func nextRequestID() -> String {
        state.withLock {
            $0.requestCounter += 1
            return "req_\($0.requestCounter)"
        }
    }
}
