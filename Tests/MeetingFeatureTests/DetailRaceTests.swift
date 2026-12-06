import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import Testing
import TranscriptDomain

private let at = Date(timeIntervalSince1970: 1_800_000_000)

private let finalLines = LineNumbering.numbered([
    Utterance(id: UUID(0), speaker: .me, start: 1, end: 2, text: "始めます"),
    Utterance(id: UUID(1), speaker: .me, start: 30, end: 31, text: "確定版で増えた行"),
    Utterance(id: UUID(2), speaker: .me, start: 65, end: 70, text: "見積もりを出します"),
])

private func data(_ id: String) -> MeetingDetailData {
    MeetingDetailData(meetingID: id, lines: finalLines, naming: .final)
}

private func turn(_ n: Int, _ seconds: TimeInterval, refs: [ChatRef] = []) -> ChatTurn {
    ChatTurn(id: UUID(n), askedAt: at.addingTimeInterval(seconds), question: "q\(n)", answer: "a\(n)", refs: refs)
}

@MainActor
@Suite struct DetailRaceTests {
    @Test func 閉じたあとに届いた中身では開き直さない() async {
        let gate = AsyncStream<Void>.makeStream()
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in
                for await _ in gate.stream { break }
                return data(id)
            }
        }
        await store.send(.openTapped("a")) {
            $0.rooms.append(MeetingFeature.Room(id: "a"))
            $0.windowRequests.append("a")
        }
        await store.send(.roomClosed("a")) { $0.rooms = [] }
        gate.continuation.yield()
        gate.continuation.finish()
        await store.finish()
        // 止め損ねて届いても捨てる
        await store.send(.detailLoaded(data("a")))
        #expect(store.state.rooms.isEmpty)
    }

    @Test func 続けて別の会議を開くと会議ごとに窓を頼み中身を取り違えない() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in data(id) }
        }
        store.exhaustivity = .off
        await store.send(.openTapped("a"))
        await store.send(.openTapped("b"))
        await store.send(.detailLoaded(data("a")))
        await store.finish()
        #expect(store.state.rooms.ids == ["a", "b"])
        #expect(store.state.rooms[id: "a"]?.data == data("a"))
        #expect(store.state.rooms[id: "b"]?.data == data("b"))
        #expect(store.state.windowRequests == ["a", "b"])
    }

    @Test func 履歴を読む間に届いた答えは落とさず2度並べない() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a"))]
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.meetings = { [] }
        }
        let scope = "a"
        await store.send(.chat(.answered(scope, requestID: 1, turn(3, 30)))) { $0.rooms[id: "a"]?.chat.turns = [turn(3, 30)] }
        await store.receive(\.meetingsLoaded)
        // 読んだ履歴に答えが入っていない（読んでから書いた）
        await store.send(.chat(.historyLoaded(scope, [turn(1, 10)]))) { $0.rooms[id: "a"]?.chat.turns = [turn(1, 10), turn(3, 30)] }
        // 読んだ履歴に答えが入っている
        await store.send(.chat(.historyLoaded(scope, [turn(1, 10), turn(3, 30)])))
        await store.send(.chat(.answered(scope, requestID: 1, turn(3, 30))))
        await store.receive(\.meetingsLoaded)
    }

    @Test func 文字起こしが変わったあとの根拠は時刻の近い行を開き時刻が無ければ開かない() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a"))]
        let store = TestStore(initialState: state) { MeetingFeature() }
        let scope = "a"
        // ① の #2（65 秒）で答えた根拠は、確定版の #3
        let live = ChatRef(line: 2, start: 65, basis: ChatBasis(source: .live))
        await store.send(.chat(.refTapped(scope, live))) { $0.rooms[id: "a"]?.highlighted = [3] }
        await store.send(.chat(.refTapped(scope, ChatRef(line: 1, basis: ChatBasis(source: .final))))) { $0.rooms[id: "a"]?.highlighted = [1] }
        // 前の版で議事録を根拠に振った番号で、時刻の無い根拠は開かない
        await store.send(.chat(.refTapped(scope, ChatRef(line: 2, basis: ChatBasis(source: .final, minutesCreatedAt: at.addingTimeInterval(-3600))))))
    }

    @Test func 会議ごとの操作はその会議にだけ効き閉じた会議には効かない() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a")), MeetingFeature.Room(data: data("b"))]
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.room("b", .refTapped(2))) { $0.rooms[id: "b"]?.highlighted = [2] }
        await store.send(.room("c", .refTapped(1)))
        await store.send(.roomClosed("b")) { $0.rooms.remove(id: "b") }
        await store.send(.room("b", .refTapped(1)))
        await store.send(.detailLoaded(data("b")))
    }

    @Test func 読み込む前に別の根拠から開き直すと後の行に印を付ける() async {
        let gate = AsyncStream<Void>.makeStream()
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in
                for await _ in gate.stream { break }
                return data(id)
            }
        }
        let first = ChatRef(meetingID: "a", line: 1)
        let second = ChatRef(meetingID: "a", line: 3)
        await store.send(.search(.resultTapped("a", line: 1))) {
            $0.rooms.append(MeetingFeature.Room(id: "a", pendingLine: first))
            $0.windowRequests.append("a")
        }
        await store.send(.search(.resultTapped("a", line: 3))) { $0.rooms[id: "a"]?.pendingLine = second }
        gate.continuation.yield()
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"] = MeetingFeature.Room(data: data("a"), highlighted: [3]) }
        gate.continuation.finish()
    }

    @Test func 辞書を保存すると開いている会議を全部読み直す() async {
        var state = MeetingFeature.State()
        state.rooms = [MeetingFeature.Room(data: data("a")), MeetingFeature.Room(data: data("b"))]
        let read = LockIsolated<[String]>([])
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in
                read.withValue { $0.append(id) }
                return data(id)
            }
        }
        store.exhaustivity = .off
        await store.send(.glossary(.saved(Glossary())))
        await store.finish()
        #expect(Set(read.value) == ["a", "b"])
    }

    @Test func 窓が出たら読み開いた窓の頼みを消し同じ会議は2度読まない() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.detail = { id in data(id) }
        }
        await store.send(.openTapped("a")) {
            $0.rooms.append(MeetingFeature.Room(id: "a"))
            $0.windowRequests = ["a"]
        }
        await store.receive(\.detailLoaded) { $0.rooms[id: "a"] = MeetingFeature.Room(data: data("a")) }
        await store.send(.windowsOpened(["a"])) { $0.windowRequests = [] }
        await store.send(.roomOpened("a"))
        await store.send(.openTapped("a")) { $0.windowRequests = ["a"] }
        await store.send(.roomOpened("b")) { $0.rooms.append(MeetingFeature.Room(id: "b")) }
        await store.receive(\.detailLoaded) { $0.rooms[id: "b"] = MeetingFeature.Room(data: data("b")) }
    }
}
