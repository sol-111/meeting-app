import Foundation
import MeetingDomain
import Testing

@Suite struct MeetingAppTests {
    func process(_ id: UInt32, _ bundleID: String, running: Bool = false) -> AudioProcess {
        AudioProcess(objectID: id, pid: Int32(id), bundleID: bundleID, isRunningOutput: running)
    }

    @Test func 本体と子プロセスをバンドルIDの前方一致で選ぶ() {
        let list = [
            process(1, "com.google.Chrome.helper.renderer"),
            process(2, "com.google.Chrome"),
            process(3, "com.google.ChromeEvil"),
            process(4, "com.microsoft.teams2"),
            process(5, "com.microsoft.teams2.helper"),
            process(6, "us.zoom.xos"),
            process(7, "us.zoom.CptHost"),
            process(8, "com.apple.WebKit.GPU"),
            process(2, "com.google.Chrome"),
        ]
        #expect(MeetingApp.chrome.select(from: list).map(\.objectID) == [2, 1])
        #expect(MeetingApp.teams.select(from: list).map(\.objectID) == [4, 5])
        #expect(MeetingApp.zoom.select(from: list).map(\.objectID) == [7, 6])
    }

    @Test func 音の大きさをdBFSにする() {
        #expect(AudioLevel.dbfs(rms: 1) == 0)
        #expect(abs(AudioLevel.dbfs(rms: 0.1) - -20) < 0.001)
        #expect(AudioLevel.dbfs(rms: 0) == -160)
        #expect(AudioLevel.dbfs(rms: .nan) == -160)
        let samples: [Float] = [1, -1, 1, -1]
        samples.withUnsafeBufferPointer { #expect(AudioLevel.rms($0) == 1) }
        [Float]().withUnsafeBufferPointer { #expect(AudioLevel.rms($0) == 0) }
    }
}
