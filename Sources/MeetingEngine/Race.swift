import Foundation
import Synchronization

/// 待ちに上限を付ける。`work` が `timeout` までに終われば true、過ぎれば false を返す。
/// 過ぎたときは `work` を待たずに戻る（`withTaskGroup` は抜けるときに子の終わりを待つので、取り消しに応じない処理には使えない）
enum Deadline {
    static func wait(_ timeout: Duration, for work: @escaping @Sendable () async -> Void) async -> Bool {
        let gate = ResumeOnce()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            gate.set(continuation)
            Task {
                await work()
                gate.resume(true)
            }
            Task {
                try? await Task.sleep(for: timeout)
                gate.resume(false)
            }
        }
    }
}

/// 継続を 1 度だけ再開する
private final class ResumeOnce: Sendable {
    private let state = Mutex<CheckedContinuation<Bool, Never>?>(nil)

    func set(_ continuation: CheckedContinuation<Bool, Never>) {
        state.withLock { $0 = continuation }
    }

    func resume(_ value: Bool) {
        let continuation = state.withLock { c -> CheckedContinuation<Bool, Never>? in
            defer { c = nil }
            return c
        }
        continuation?.resume(returning: value)
    }
}
