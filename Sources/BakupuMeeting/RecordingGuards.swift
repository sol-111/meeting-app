import AppKit
import AppLogging
import Foundation
import MeetingDomain
import Synchronization

/// SIGTERM・SIGINT を主スレッドでない列で受け、録音のファイルを閉じてから終える（docs/decisions/2026-12-04_meeting-recording-safety.md）
final class TerminationSignals: Sendable {
    static let graceSeconds: Double = 3
    private static let log = AppLog.logger("TerminationSignals")
    // swiftlint:disable:next dispatch_queue
    private let queue = DispatchQueue(label: "com.muramoto-co.bakupu-meeting.signals", qos: .userInitiated) // 信号の口（DispatchSource）は列を求める。主スレッドが固まっていても動く列で受ける
    private let sources = Mutex<[any DispatchSourceSignal]>([])
    private let close: @Sendable () -> String?

    init(close: @escaping @Sendable () -> String?) {
        self.close = close
    }

    func start() {
        let made = [SIGTERM, SIGINT].map { number -> any DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [weak self] in self?.received(number) }
            source.resume()
            return source
        }
        sources.withLock { $0 = made }
    }

    private func received(_ number: Int32) {
        let id = close()
        Self.log.notice("終了の信号 \(number, privacy: .public) を受けました（録音を閉じた: \(id != nil, privacy: .public)）")
        Task { @MainActor in NSApp.terminate(nil) }
        queue.asyncAfter(deadline: .now() + Self.graceSeconds) {
            Self.log.warning("終了の信号のあと \(Self.graceSeconds, privacy: .public) 秒で終わらないので、そのまま終えます")
            exit(0)
        }
    }
}

/// 主スレッドの固まりを別のスレッドから見てログに残す（直さない。起きたかを後から確かめるため）
final class MainThreadWatch: Sendable {
    static let pollSeconds: Double = 1
    private static let log = AppLog.logger("MainThreadWatch")
    // swiftlint:disable:next dispatch_queue
    private let queue = DispatchQueue(label: "com.muramoto-co.bakupu-meeting.main-watch", qos: .utility) // 主スレッドとも協調スレッドの溜まりとも別の列で見張る
    private let state = Mutex(MainThreadStall(now: Date()))
    private let timer = Mutex<(any DispatchSourceTimer)?>(nil)
    private let isRecording: @Sendable () -> Bool

    init(isRecording: @escaping @Sendable () -> Bool) {
        self.isRecording = isRecording
    }

    func start() {
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + Self.pollSeconds, repeating: Self.pollSeconds)
        source.setEventHandler { [weak self] in self?.poll() }
        source.resume()
        timer.withLock { $0 = source }
    }

    private func poll() {
        if let event = state.withLock({ $0.poll(now: Date()) }) { report(event) }
        Task { @MainActor [weak self] in
            guard let self, let event = state.withLock({ $0.responded(at: Date()) }) else { return }
            report(event)
        }
    }

    private func report(_ event: MainThreadStall.Event) {
        let recording = isRecording()
        switch event {
        case let .began(seconds):
            Self.log.error("主スレッドが \(seconds, format: .fixed(precision: 1), privacy: .public) 秒応答しません（録音中: \(recording, privacy: .public)）")
        case let .ended(seconds):
            Self.log.warning("主スレッドが戻りました（\(seconds, format: .fixed(precision: 1), privacy: .public) 秒固まっていた・録音中: \(recording, privacy: .public)）")
        }
    }
}
