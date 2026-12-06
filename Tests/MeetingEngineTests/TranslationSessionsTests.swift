import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain
import Translation

private struct Interrupted: Error {}

private final class FakeSession: TranslatingSession {
    let language: MeetingLanguage
    private let failures: Mutex<[any Error]>
    private let board: SessionBoard

    init(_ language: MeetingLanguage, failures: [any Error], board: SessionBoard) {
        self.language = language
        self.failures = Mutex(failures)
        self.board = board
    }

    func translate(_ texts: [String]) async throws -> [String] {
        board.began()
        defer { board.ended() }
        while !board.isOpen {
            try await Task.sleep(for: .milliseconds(2))
        }
        if let failure = failures.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
        return texts.map { "\(language.code):\($0)" }
    }
}

private final class SessionBoard: Sendable {
    private struct State {
        var made: [MeetingLanguage] = []
        var running = 0
        var mostRunning = 0
        var calls = 0
        var failures: [[any Error]] = []
        var open = true
    }

    private let state: Mutex<State>

    init(failures: [[any Error]] = [], open: Bool = true) {
        state = Mutex(State(failures: failures, open: open))
    }

    var made: [MeetingLanguage] { state.withLock { $0.made } }
    var mostRunning: Int { state.withLock { $0.mostRunning } }
    var calls: Int { state.withLock { $0.calls } }
    var isOpen: Bool { state.withLock { $0.open } }

    func open() {
        state.withLock { $0.open = true }
    }

    func began() {
        state.withLock {
            $0.calls += 1
            $0.running += 1
            $0.mostRunning = max($0.mostRunning, $0.running)
        }
    }

    func ended() {
        state.withLock { $0.running -= 1 }
    }

    func sessions() -> TranslationSessions {
        TranslationSessions { [self] language in
            let failures = state.withLock {
                $0.made.append(language)
                return $0.failures.isEmpty ? [] : $0.failures.removeFirst()
            }
            return FakeSession(language, failures: failures, board: self)
        }
    }
}

struct TranslationSessionsTests {
    @Test func 同じ言語の組は10行続けて訳してもセッションを1つだけ作る() async throws {
        let board = SessionBoard()
        let sessions = board.sessions()
        for index in 0..<10 {
            #expect(try await sessions.translate(["line \(index)"], from: .english) == ["en:line \(index)"])
        }
        #expect(board.made == [.english])
        #expect(board.calls == 10)
    }

    @Test func 言語の組ごとにセッションを持つ() async throws {
        let board = SessionBoard()
        let sessions = board.sessions()
        _ = try await sessions.translate(["a"], from: .english)
        _ = try await sessions.translate(["あ"], from: .japanese)
        _ = try await sessions.translate(["b"], from: .english)
        _ = try await sessions.translate(["い"], from: .japanese)
        #expect(board.made == [.english, .japanese])
    }

    @Test func 接続が切れたらセッションを作り直して1回だけやり直す() async throws {
        let broken = SessionBoard(failures: [[Interrupted()]])
        let retrying = broken.sessions()
        #expect(try await retrying.translate(["a"], from: .english) == ["en:a"])
        #expect(broken.made == [.english, .english])
        #expect(broken.calls == 2)
        #expect(try await retrying.translate(["b"], from: .english) == ["en:b"])
        #expect(broken.made.count == 2)
    }

    @Test func 作り直しても切れたら失敗にして次の頼みで作り直す() async throws {
        let board = SessionBoard(failures: [[Interrupted()], [Interrupted()]])
        let sessions = board.sessions()
        await #expect(throws: TranslationFailure.failed) {
            try await sessions.translate(["a"], from: .english)
        }
        #expect(board.made.count == 2)
        #expect(board.calls == 2)
        #expect(try await sessions.translate(["a"], from: .english) == ["en:a"])
        #expect(board.made.count == 3)
    }

    @Test func 言語のデータが無いときはやり直さずnotInstalledを返す() async throws {
        let board = SessionBoard(failures: [[TranslationError.notInstalled]])
        let sessions = board.sessions()
        await #expect(throws: TranslationFailure.notInstalled) {
            try await sessions.translate(["a"], from: .english)
        }
        #expect(board.calls == 1)
        #expect(try await sessions.translate(["a"], from: .english) == ["en:a"])
        #expect(board.made.count == 2)
    }

    @Test func 数の合わない訳はやり直さずに失敗にする() async throws {
        let board = SessionBoard(failures: [[TranslationFailure.failed]])
        let sessions = board.sessions()
        await #expect(throws: TranslationFailure.failed) {
            try await sessions.translate(["a"], from: .english)
        }
        #expect(board.calls == 1)
    }

    @Test func 空の頼みはセッションを作らない() async throws {
        let board = SessionBoard()
        #expect(try await board.sessions().translate([], from: .english).isEmpty)
        #expect(board.made.isEmpty)
    }

    @Test func 同時に頼まれても1本ずつ訳し全部に答える() async throws {
        let board = SessionBoard(open: false)
        let sessions = board.sessions()
        let results = try await withThrowingTaskGroup(of: [String].self) { group in
            for index in 0..<6 {
                let language: MeetingLanguage = index.isMultiple(of: 2) ? .english : .japanese
                group.addTask { try await sessions.translate(["\(index)"], from: language) }
            }
            while board.calls == 0 {
                try await Task.sleep(for: .milliseconds(2))
            }
            try await Task.sleep(for: .milliseconds(30))
            #expect(board.calls == 1)
            board.open()
            var all: [[String]] = []
            for try await result in group { all.append(result) }
            return all
        }
        #expect(results.count == 6)
        #expect(board.mostRunning == 1)
        #expect(board.made.count == 2)
    }

    @Test func 待っている間に取り消された頼みは訳さずcancelledを返す() async throws {
        let board = SessionBoard(open: false)
        let sessions = board.sessions()
        let first = Task { try await sessions.translate(["a"], from: .english) }
        while board.calls == 0 {
            try await Task.sleep(for: .milliseconds(2))
        }
        let second = Task { try await sessions.translate(["b"], from: .english) }
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()
        board.open()
        #expect(try await first.value == ["en:a"])
        await #expect(throws: TranslationFailure.cancelled) {
            try await second.value
        }
        #expect(board.calls == 1)
    }
}
