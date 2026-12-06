import Foundation
import MeetingDomain
import Testing

@Suite struct MeetingMicrophoneUseTests {
    func process(_ pid: Int32, _ bundleID: String, input: Bool = true, output: Bool = false) -> AudioProcess {
        AudioProcess(objectID: UInt32(pid), pid: pid, bundleID: bundleID, isRunningOutput: output, isRunningInput: input)
    }

    @Test func マイクを使っている会議のアプリだけを拾う() {
        let list = [
            process(1, "com.microsoft.teams2.modulehost"),
            process(2, "us.zoom.xos", input: false, output: true),
            process(3, "com.google.Chrome.helper"),
            process(4, "com.apple.WebKit.GPU"),
            process(5, "com.tinyspeck.slackmacgap.helper", input: false),
            process(6, "Cisco-Systems.Spark"),
            process(7, "company.thebrowser.dia"),
            process(8, "com.microsoft.edgemac.helper"),
        ]
        #expect(MeetingMicrophoneUse.apps(in: list, excludingPID: 0) == [.teams, .chrome, .webex, .arc, .edge])
    }

    @Test func 自分のアプリとHQのマイクは手がかりにしない() {
        let list = [
            process(10, "com.muramoto-co.bakupu-meeting"),
            process(11, "com.muramoto-co.bakupu-hq"),
            process(12, "com.microsoft.teams2"),
        ]
        #expect(MeetingMicrophoneUse.apps(in: list, excludingPID: 12).isEmpty)
        #expect(MeetingMicrophoneUse.apps(in: list, excludingPID: 10) == [.teams])
    }

    @Test func 似た名前のバンドルIDは会議のアプリにしない() {
        let list = [process(1, "com.google.ChromeEvil"), process(2, "com.microsoft.teamsx"), process(3, "org.mozilla.firefoxish")]
        #expect(MeetingMicrophoneUse.apps(in: list, excludingPID: 0).isEmpty)
    }
}

@Suite struct MeetingDetectionTests {
    @Test func マイクを使い始めたら1回だけ勧める() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: false)
        #expect(detection.offer == .teams)
        detection.update(active: [.teams], busy: false)
        #expect(detection.offer == .teams)
        detection.dismiss()
        detection.update(active: [.teams], busy: false)
        #expect(detection.offer == nil)
    }

    @Test func マイクを使い終えたら次の会議でまた勧める() {
        var detection = MeetingDetection()
        detection.update(active: [.zoom], busy: false)
        detection.dismiss()
        detection.update(active: [], busy: false)
        #expect(detection.offer == nil)
        detection.update(active: [.zoom], busy: false)
        #expect(detection.offer == .zoom)
    }

    @Test func 知らせを出したまま使い終えたら引っ込める() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: false)
        detection.update(active: [], busy: false)
        #expect(detection.offer == nil)
    }

    @Test func 録音中と取り込みの途中は出さず録音のあとも同じ会議には出さない() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: true)
        #expect(detection.offer == nil)
        detection.settle(busy: false)
        #expect(detection.offer == nil)
        detection.update(active: [.teams, .slack], busy: false)
        #expect(detection.offer == .slack)
    }

    @Test func 出している知らせは録音を始めたら引っ込める() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: false)
        detection.settle(busy: true)
        #expect(detection.offer == nil)
        detection.settle(busy: false)
        #expect(detection.offer == nil)
    }

    @Test func 閉じたら同時に使っている他のアプリにも続けて出さない() {
        var detection = MeetingDetection()
        detection.update(active: [.teams, .chrome], busy: false)
        #expect(detection.offer == .teams)
        detection.dismiss()
        detection.settle(busy: false)
        #expect(detection.offer == nil)
    }

    @Test func 外したアプリと切にしたときは出さない() {
        var detection = MeetingDetection(settings: MeetingDetectionSettings(enabled: true, apps: [.zoom]))
        detection.update(active: [.teams], busy: false)
        #expect(detection.offer == nil)
        detection.settings.apps.insert(.teams)
        detection.settle(busy: false)
        #expect(detection.offer == .teams)
        detection.settings.apps.remove(.teams)
        detection.settle(busy: false)
        #expect(detection.offer == nil)

        var off = MeetingDetection(settings: MeetingDetectionSettings(enabled: false))
        off.update(active: [.teams], busy: false)
        #expect(off.offer == nil)
    }

    @Test func 設定を戻すと覚えた会議を忘れる() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: false)
        detection.reset(MeetingDetectionSettings(enabled: false))
        #expect(detection.offer == nil && detection.active.isEmpty && detection.handled.isEmpty)
    }
}

@Suite struct MeetingDetectionSettingsTests {
    @Test func 既定は入で全部のアプリ() {
        let settings = MeetingDetectionSettings()
        #expect(settings.enabled)
        #expect(settings.apps == Set(MeetingApp.allCases))
    }

    @Test func 知らないアプリの名前は捨てて読む() throws {
        let data = Data(#"{"enabled":false,"apps":["teams","skype"]}"#.utf8)
        let settings = try JSONDecoder().decode(MeetingDetectionSettings.self, from: data)
        #expect(settings == MeetingDetectionSettings(enabled: false, apps: [.teams]))
    }

    @Test func 古い開始の選択には自動検出の既定を入れる() throws {
        let preferences = try MeetingPreferences.decode(Data(#"{"microphone":"builtIn"}"#.utf8))
        #expect(preferences.detection == MeetingDetectionSettings())
        let saved = MeetingPreferences(detection: MeetingDetectionSettings(enabled: false, apps: [.zoom, .teams]))
        #expect(try MeetingPreferences.decode(MeetingPreferences.encode(saved)) == saved)
    }
}

@Suite struct RecordingPromptTests {
    func recording(_ apps: Set<MeetingApp>) -> MeetingDetection {
        var detection = MeetingDetection()
        detection.update(active: apps, busy: true)
        detection.beginRecording()
        return detection
    }

    @Test func 録った会議のアプリがマイクを使い終えたら止めるかを聞く() {
        var detection = recording([.teams])
        #expect(detection.recorded == [.teams])
        detection.update(active: [], busy: true, recording: true)
        #expect(detection.prompt == .ended(.teams))
        detection.update(active: [], busy: true, recording: true)
        #expect(detection.prompt == .ended(.teams))
    }

    @Test func 問いの間にマイクが戻れば問いを下げる() {
        var detection = recording([.teams])
        detection.update(active: [], busy: true, recording: true)
        detection.update(active: [.teams], busy: true, recording: true)
        #expect(detection.prompt == nil)
    }

    @Test func 続けると同じ録音では終わりを聞き直さない() {
        var detection = recording([.zoom])
        detection.update(active: [], busy: true, recording: true)
        detection.keepRecording()
        detection.update(active: [.zoom], busy: true, recording: true)
        detection.update(active: [], busy: true, recording: true)
        #expect(detection.prompt == nil)
    }

    @Test func 別の会議のアプリが使い始めたら次の会議を録るかを聞く() {
        var detection = recording([.teams])
        detection.update(active: [.teams, .zoom], busy: true, recording: true)
        #expect(detection.prompt == .next(.zoom))
        detection.keepRecording()
        #expect(detection.recorded == [.teams, .zoom])
        detection.update(active: [.zoom], busy: true, recording: true)
        #expect(detection.prompt == nil)
    }

    @Test func 終わりを聞いている間に別のアプリが始めたら次の会議の問いに替える() {
        var detection = recording([.teams])
        detection.update(active: [], busy: true, recording: true)
        detection.update(active: [.chrome], busy: true, recording: true)
        #expect(detection.prompt == .next(.chrome))
        detection.update(active: [], busy: true, recording: true)
        #expect(detection.prompt == .ended(.teams))
    }

    @Test func 会議のアプリ無しで始めた録音は後から使い始めたアプリをその会議とみなす() {
        var detection = recording([])
        detection.update(active: [.slack], busy: true, recording: true)
        #expect(detection.prompt == nil)
        #expect(detection.recorded == [.slack])
        detection.update(active: [], busy: true, recording: true)
        #expect(detection.prompt == .ended(.slack))
    }

    @Test func 見ないアプリでは聞かず録音を終えたら忘れる() {
        var detection = MeetingDetection(settings: MeetingDetectionSettings(apps: [.teams]))
        detection.update(active: [.teams], busy: true)
        detection.beginRecording()
        detection.update(active: [.teams, .chrome], busy: true, recording: true)
        #expect(detection.prompt == nil)
        detection.update(active: [.chrome], busy: true, recording: true)
        #expect(detection.prompt == .ended(.teams))
        detection.endRecording()
        #expect(detection.prompt == nil && detection.recorded.isEmpty && !detection.endAnswered)
    }

    @Test func 録音していなければ聞かない() {
        var detection = MeetingDetection()
        detection.update(active: [.teams], busy: false)
        detection.update(active: [.zoom], busy: false)
        #expect(detection.prompt == nil)
    }
}
