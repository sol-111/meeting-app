import Foundation
@testable import MeetingEngine
import Testing

/// エンジンが付ける名前に、アプリの名前を書き込まない（動いているアプリの識別子から作る）
@Suite struct EngineNamesTests {
    @Test func 処理の列は動いているアプリの識別子から作り無ければ既定の名前() {
        #expect(EngineNames.queue("microphone", bundleID: "com.example.app") == "com.example.app.meeting.microphone")
        #expect(EngineNames.queue("microphone", bundleID: nil) == "MeetingEngine.meeting.microphone")
        #expect(EngineNames.queue("microphone", bundleID: "") == "MeetingEngine.meeting.microphone")
    }

    @Test func 音声の機器はアプリの名前から作り無ければ既定の名前() {
        #expect(EngineNames.device("meeting tap", appName: "Example") == "Example meeting tap")
        #expect(EngineNames.device("meeting tap", appName: nil) == "MeetingEngine meeting tap")
        #expect(EngineNames.device("meeting tap", appName: "") == "MeetingEngine meeting tap")
    }

    @Test func 一時フォルダはアプリの名前を含まず毎回違う() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(EngineNames.temporaryDirectory("advisor", id: id) == "meeting-advisor-00000000-0000-0000-0000-000000000001")
        #expect(EngineNames.temporaryDirectory("brief") != EngineNames.temporaryDirectory("brief"))
    }
}
