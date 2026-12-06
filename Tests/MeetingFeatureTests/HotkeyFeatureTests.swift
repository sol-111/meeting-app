import ComposableArchitecture
import Foundation
import MeetingClient
import MeetingDomain
@testable import MeetingFeature
import SwiftUI
import Testing
import TranscriptDomain

@MainActor
@Suite struct HotkeyFeatureTests {
    let meta = MeetingMeta(id: "2026-12-03_100000", setup: MeetingSetup(scene: .web), startedAt: Date(timeIntervalSince1970: 0))

    @Test func 押したときの判定は録音の段と浮いた窓で決まる() {
        var state = MeetingFeature.State()
        state.floating.whileRecording = true
        #expect(state.hotkeyOutcome(.toggleRecording) == .start)
        #expect(state.hotkeyOutcome(.toggleFloating) == .ignored(.notRecording))
        state.phase = .starting
        #expect(state.hotkeyOutcome(.toggleRecording) == .ignored(.starting))
        #expect(state.hotkeyOutcome(.toggleFloating) == .toggleFloatingSize)
        state.phase = .recording(meta)
        #expect(state.hotkeyOutcome(.toggleRecording) == .stop)
        state.floating.dismissed = true
        #expect(state.hotkeyOutcome(.toggleFloating) == .showFloating)
        state.phase = .stopping
        #expect(state.hotkeyOutcome(.toggleRecording) == .ignored(.stopping))
        state.hotkeys.settings.enabled = false
        #expect(state.hotkeyOutcome(.toggleRecording) == .ignored(.disabled))
        #expect(state.hotkeyOutcome(.toggleFloating) == .ignored(.disabled))
    }

    @Test func 録音していないときに押すと勧めを引っ込めて開始の欄の選択で始める() async {
        let started = LockIsolated<[MeetingSetup]>([])
        var state = MeetingFeature.State()
        state.customTags = ["acme"]
        state.tags = ["acme"]
        state.detection.update(active: [.teams], busy: false)
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.start = { setup in
                started.withValue { $0.append(setup) }
                return AsyncStream { $0.finish() }
            }
            $0.meeting.meetings = { [] }
        }
        await store.send(.hotkey(.pressed(.toggleRecording))) { $0.detection.dismiss() }
        await store.receive(\.startTapped) { $0.phase = .starting }
        await store.receive(\.streamEnded) { $0.phase = .idle }
        await store.receive(\.meetingsLoaded)
        #expect(started.value.map(\.tags) == [["acme"]])
    }

    @Test func 録音中に押すと止め浮いた窓のキーは出す畳むを替える() async {
        let stopped = LockIsolated(0)
        var state = MeetingFeature.State()
        state.phase = .recording(meta)
        state.floating.dismissed = true
        let store = TestStore(initialState: state) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.stop = { stopped.withValue { $0 += 1 } }
        }
        await store.send(.hotkey(.pressed(.toggleFloating)))
        await store.receive(\.floating.shown) {
            $0.floating.dismissed = false
            $0.floating.summoned = true
        }
        await store.send(.hotkey(.pressed(.toggleFloating)))
        await store.receive(\.floating.collapseToggled) { $0.floating.collapsed = true }
        await store.send(.hotkey(.pressed(.toggleFloating)))
        await store.receive(\.floating.collapseToggled) { $0.floating.collapsed = false }
        await store.send(.hotkey(.pressed(.toggleRecording)))
        await store.receive(\.stopTapped) { $0.phase = .stopping }
        await store.finish()
        #expect(stopped.value == 1)
    }

    @Test func 切のときは何もしない() async {
        var off = MeetingFeature.State()
        off.hotkeys.settings.enabled = false
        off.phase = .recording(meta)
        let disabled = TestStore(initialState: off) { MeetingFeature() }
        await disabled.send(.hotkey(.pressed(.toggleRecording)))
    }

    @Test func 設定を読み変えると保存し登録できなかったキーは設定に出す() async throws {
        let saved = LockIsolated<[HotkeySettings]>([])
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.saveHotkeys = { settings in saved.withValue { $0.append(settings) } }
        }
        store.exhaustivity = .off
        let loaded = HotkeySettings(enabled: false)
        await store.send(.preferencesLoaded(MeetingPreferences(detection: MeetingDetectionSettings(enabled: false), hotkeys: loaded))) { $0.hotkeys.settings = loaded }

        await store.send(.hotkey(.enabledToggled(true))) { $0.hotkeys.settings.enabled = true }
        let shiftR = KeyCombo(keyCode: 15, key: "R", modifiers: [.command, .shift])
        let changed = try HotkeySettings().changing(.toggleRecording, to: shiftR)
        await store.send(.hotkey(.comboRecorded(.toggleRecording, shiftR))) { $0.hotkeys.settings = changed }
        await store.send(.hotkey(.comboRecorded(.toggleFloating, shiftR))) { $0.hotkeys.rejection = .taken(.toggleRecording) }
        await store.send(.hotkey(.resetTapped(.toggleRecording))) {
            $0.hotkeys.settings = HotkeySettings()
            $0.hotkeys.rejection = nil
        }
        await store.send(.hotkey(.registered(unregistered: [.toggleFloating]))) { $0.hotkeys.unregistered = [.toggleFloating] }
        #expect(store.state.hotkeys.active(.toggleFloating) == nil)
        #expect(store.state.hotkeys.active(.toggleRecording)?.display == "⌃⌥⌘R")
        await store.finish()
        #expect(saved.value == [HotkeySettings(), changed, HotkeySettings()])
    }

    @Test func 保存できなければバナーに出す() async {
        struct Broken: Error {}
        let store = TestStore(initialState: MeetingFeature.State()) {
            MeetingFeature()
        } withDependencies: {
            $0.meeting.saveHotkeys = { _ in throw Broken() }
        }
        await store.send(.hotkey(.enabledToggled(false))) { $0.hotkeys.settings.enabled = false }
        await store.receive(\.hotkey.saveFailed) { $0.banner = .hotkeySaveFailed }
    }

    @Test func メニューに出すキーは修飾キーと小文字の文字に写す() {
        let shortcut = HotkeySettings().combo(.toggleRecording).shortcut
        #expect(shortcut?.key == KeyEquivalent("r"))
        #expect(shortcut?.modifiers == [.command, .option, .control])
        #expect(KeyCombo(keyCode: 122, key: "F1", modifiers: [.command]).shortcut == nil)
        #expect(HotkeyCommand.toggleRecording.title == .hotkeyToggleRecording)
        #expect(HotkeyCommand.toggleFloating.title == .hotkeyToggleFloating)
        #expect(HotkeyRejection.needsCommandOrControl.message == .hotkeyRejectedModifier)
        #expect(HotkeyRejection.unsupportedKey.message == .hotkeyRejectedKey)
        #expect(HotkeyRejection.taken(.toggleFloating).message == .hotkeyRejectedTaken)
    }
}
