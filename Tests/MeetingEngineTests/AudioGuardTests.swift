import CoreAudio
import Foundation
@testable import MeetingEngine
import MeetingDomain
import Testing

/// 会議アプリの音を邪魔しない決まり（docs/decisions/2026-11-30_meeting-minutes.md「会議アプリの音を邪魔しない」）
@Suite struct AudioGuardTests {
    @Test func tapは私用で元の音を消さない() throws {
        for target in [TapTarget.processes([1]), .bundleIDs(["com.microsoft.teams2"])] {
            let description = try ProcessTapCapture.tapDescription(target)
            #expect(description.isPrivate)
            #expect(description.muteBehavior == .unmuted)
        }
    }

    /// 本番の相手の音は全体の tap（自分と HQ を除く）。これも私用で元の音を消さない
    @Test func 全体のtapは私用で元の音を消さず自分を除く() throws {
        let description = try ProcessTapCapture.tapDescription(.allExceptSelf) { [AudioObjectID(41), AudioObjectID(42)] }
        #expect(description.isPrivate)
        #expect(description.muteBehavior == .unmuted)
        #expect(description.isExclusive)
        #expect(description.processes == [AudioObjectID(41), AudioObjectID(42)])
    }

    @Test func 集約デバイスは私用で出力の機器を1つだけ含む() {
        let tap = UUID()
        let aggregate = ProcessTapCapture.aggregateDescription(outputUID: "out", tapUUID: tap)
        #expect(aggregate[kAudioAggregateDeviceIsPrivateKey] as? Bool == true)
        #expect(aggregate[kAudioAggregateDeviceMainSubDeviceKey] as? String == "out")
        #expect((aggregate[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]])?.count == 1)
        let taps = aggregate[kAudioAggregateDeviceTapListKey] as? [[String: Any]]
        #expect(taps?.first?[kAudioSubTapUIDKey] as? String == tap.uuidString)
    }

    /// 既定の機器・機器の設定を書き換える API、声の処理（VP-IO）、占有（hog）を録音の側で使わない
    @Test func 録音の側は機器の設定を書き換えない() throws {
        let forbidden = [
            "AudioObjectSetPropertyData",
            "setVoiceProcessingEnabled",
            "isVoiceProcessing",
            "kAudioDevicePropertyHogMode",
            "AVAudioSession",
        ]
        let engine = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MeetingEngine", directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(at: engine, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(files.isEmpty == false)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in forbidden {
                #expect(text.contains(word) == false, "\(file.lastPathComponent) が \(word) を使っている")
            }
        }
    }
}
