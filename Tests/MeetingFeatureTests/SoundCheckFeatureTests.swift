import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct SoundCheckFeatureTests {
    let report = SoundCheck.Report(items: [
        SoundCheck.Item(.remoteOpened(sampleRate: 16_000), .pass),
        SoundCheck.Item(.outputHFP, .warn),
    ])

    @Test func 開始の欄の選択で確かめ終わったら結果を持ち確かめる間は録音を始めない() async {
        let asked = LockIsolated<[MeetingSetup]>([])
        let report = self.report
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        var state = MeetingFeature.State()
        state.microphone = .builtIn
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.soundCheck = { setup in
                asked.withValue { $0.append(setup) }
                for await _ in gate { break }
                return report
            }
        }
        await store.send(.soundCheck(.tapped)) { $0.soundCheck = .running }
        await store.send(.startTapped)
        await store.send(.soundCheck(.tapped))
        open.yield(())
        await store.receive(\.soundCheck.finished) { $0.soundCheck = .done(self.report) }
        #expect(asked.value.map(\.microphone) == [.builtIn])
        await store.send(.soundCheck(.dismissed)) { $0.soundCheck = .idle }
    }

    @Test func 録音中などで確かめられなければそう出す() async {
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.soundCheck = { _ in nil }
        }
        await store.send(.soundCheck(.tapped)) { $0.soundCheck = .running }
        await store.receive(\.soundCheck.finished) { $0.soundCheck = .unavailable }
        #expect(SoundCheckDisplay.summary(store.state.soundCheck) == MeetingText.soundCheckUnavailable.text)
    }

    @Test func 結果の文と1行のまとめ() {
        #expect(SoundCheckDisplay.summary(.idle) == nil)
        #expect(SoundCheckDisplay.summary(.done(report)) == MeetingText.soundCheckAttention.text + MeetingText.soundCheckOutputHFP.text)
        #expect(SoundCheckDisplay.summary(.done(SoundCheck.Report(items: [SoundCheck.Item(.disk(nil), .pass)]))) == MeetingText.soundCheckPassed.text)
        #expect(SoundCheckDisplay.line(report.items[0]) == "\(MeetingText.soundCheckRemote.text)・16 kHz")
        #expect(SoundCheckDisplay.hertz(48_000) == "48 kHz")
        #expect(SoundCheckDisplay.hertz(44_100) == "44.1 kHz")
        #expect(SoundCheckDisplay.line(SoundCheck.Item(.microphoneFailed(.microphoneDenied), .fail)) == MeetingText.failMicrophoneDenied.text)
        #expect(SoundCheckDisplay.symbol(.fail) == "xmark.octagon.fill")
        #expect(SoundCheckDisplay.symbol(.warn) == "exclamationmark.triangle.fill")
        #expect(SoundCheckDisplay.symbol(.pass) == "checkmark.circle.fill")
        #expect(SoundCheckDisplay.summary(.running) == MeetingText.soundCheckRunning.text)
        #expect(SoundCheckState.running.report == nil)
        #expect(SoundCheckState.done(report).report == report)
    }

    @Test func 項目ごとの文() {
        let status = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)
        let lines: [(SoundCheck.Finding, String)] = [
            (.microphoneOpened(status, sampleRate: 48_000), "\(MeetingMessages.microphoneLine(status))・48 kHz"),
            (.microphoneOpened(nil, sampleRate: 800), "\(MeetingText.soundCheckMicrophone.text)・800 Hz"),
            (.microphoneFrames(ratio: 0.333), String(format: MeetingText.soundCheckMicrophoneFrames.text, "0.33")),
            (.microphoneQuiet, MeetingText.soundCheckMicrophoneQuiet.text),
            (.remoteFailed, MeetingText.remoteUnavailable.text),
            (.remoteFrames(ratio: 3), String(format: MeetingText.soundCheckRemoteFrames.text, "3.00")),
            (.outputHFP, MeetingText.soundCheckOutputHFP.text),
            (.disk(nil), MeetingText.soundCheckDiskUnknown.text),
            (.disk(2_000_000_000), String(format: MeetingText.soundCheckDisk.text, ByteCountFormatter.string(fromByteCount: 2_000_000_000, countStyle: .file))),
            (.claudeMissing, MeetingText.soundCheckClaudeMissing.text),
            (.modelsMissing, MeetingText.soundCheckModelsMissing.text),
        ]
        for (finding, text) in lines {
            #expect(SoundCheckDisplay.line(SoundCheck.Item(finding, .warn)) == text)
        }
    }
}
