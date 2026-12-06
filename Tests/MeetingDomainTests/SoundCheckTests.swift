import Foundation
@testable import MeetingDomain
import Testing

@Suite struct SoundCheckTests {
    let status = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)

    func facts(
        microphone: SoundCheck.MicrophoneOutcome? = nil, remote: SoundCheck.RemoteOutcome = .opened(SoundCheck.Track(frames: 240_000, sampleRate: 48_000, peakDBFS: -90)),
        hfp: Bool = false, free: Int64? = 50_000_000_000, claude: Bool = true, models: Bool = true
    ) -> SoundCheck.Facts {
        SoundCheck.Facts(
            seconds: 5, microphone: microphone ?? .opened(SoundCheck.Track(frames: 240_000, sampleRate: 48_000, peakDBFS: -20), status),
            remote: remote, outputLooksHFP: hfp, freeBytes: free, claudeFound: claude, modelsReady: models
        )
    }

    @Test func 両方開けて届く量が合い声が届けば合格() {
        let report = SoundCheck.judge(facts())
        #expect(report.result == .pass)
        #expect(report.worst == nil)
        #expect(report.items.map(\.result) == [.pass, .pass, .pass])
    }

    @Test func 相手の音が三分の一しか届かなければ不合格にする() {
        let report = SoundCheck.judge(facts(remote: .opened(SoundCheck.Track(frames: 80_000, sampleRate: 48_000, peakDBFS: nil))))
        #expect(report.result == .fail)
        #expect(report.worst?.finding == .remoteFrames(ratio: 80_000.0 / 48_000 / 5))
    }

    @Test func マイクを開けない許可が無いは不合格で他の項目も出す() {
        let report = SoundCheck.judge(facts(microphone: .failed(.microphoneDenied), remote: .notNeeded, claude: false))
        #expect(report.items == [
            SoundCheck.Item(.microphoneFailed(.microphoneDenied), .fail),
            SoundCheck.Item(.disk(50_000_000_000), .pass),
            SoundCheck.Item(.claudeMissing, .warn),
        ])
        #expect(report.worst == SoundCheck.Item(.microphoneFailed(.microphoneDenied), .fail))
    }

    @Test func 声が届かないHFPモデルが無いは注意で空きが足りなければ不合格() {
        let quiet = SoundCheck.MicrophoneOutcome.opened(SoundCheck.Track(frames: 240_000, sampleRate: 48_000, peakDBFS: -70), status)
        let warned = SoundCheck.judge(facts(microphone: quiet, hfp: true, models: false))
        #expect(warned.result == .warn)
        #expect(warned.items.filter { $0.result == .warn }.map(\.finding) == [.microphoneQuiet, .outputHFP, .modelsMissing])
        #expect(SoundCheck.judge(facts(free: 1_000_000_000)).result == .fail)
        #expect(SoundCheck.judge(facts(free: nil)).result == .pass)
    }

    @Test func 開いた経路で音が1つも届かなければ不合格() {
        let silent = SoundCheck.MicrophoneOutcome.opened(SoundCheck.Track(frames: 0, sampleRate: 0, peakDBFS: nil), nil)
        let report = SoundCheck.judge(facts(microphone: silent))
        #expect(report.items.contains(SoundCheck.Item(.microphoneFrames(ratio: 0), .fail)))
    }
}
