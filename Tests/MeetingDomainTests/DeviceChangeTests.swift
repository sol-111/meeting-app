import Foundation
@testable import MeetingDomain
import Testing

@Suite struct DeviceChangeTests {
    let mic = OpenedAudio(device: 89, shape: AudioShape(sampleRate: 48000, channels: 1))

    @Test func 機器も形式も同じなら作り直さず止まっていれば動かし直す() {
        #expect(DeviceChange.reaction(opened: mic, now: mic, running: true) == .keep)
        #expect(DeviceChange.reaction(opened: mic, now: mic, running: false) == .restart)
        let jitter = OpenedAudio(device: 89, shape: AudioShape(sampleRate: 48000.4, channels: 1))
        #expect(DeviceChange.reaction(opened: mic, now: jitter, running: true) == .keep)
    }

    @Test func 機器か形式が変わったか読めなければ作り直す() {
        let other = OpenedAudio(device: 72, shape: mic.shape)
        let rate = OpenedAudio(device: 89, shape: AudioShape(sampleRate: 44100, channels: 1))
        let channels = OpenedAudio(device: 89, shape: AudioShape(sampleRate: 48000, channels: 2))
        for now in [other, rate, channels] {
            #expect(DeviceChange.reaction(opened: mic, now: now, running: true) == .reopen)
            #expect(DeviceChange.reaction(opened: mic, now: now, running: false) == .reopen)
        }
        #expect(DeviceChange.reaction(opened: mic, now: nil, running: true) == .reopen)
    }

    @Test func マイクは開いた機器で動き音が届いていれば続け止まっていれば動かし直す() {
        let reaction = { (running: Bool) in
            DeviceChange.microphoneReaction(opened: mic, desired: 89, unitDevice: 89, shape: mic.shape, running: running, stalled: false)
        }
        #expect(reaction(true) == .keep)
        #expect(reaction(false) == .restart)
    }

    @Test func マイクは開くべき機器か実際の機器か形式が違うか音が途切れていれば開き直す() {
        let rate = AudioShape(sampleRate: 44100, channels: 1)
        let cases: [(desired: UInt32?, unit: UInt32?, shape: AudioShape, stalled: Bool)] = [
            (72, 89, mic.shape, false),
            (nil, 89, mic.shape, false),
            (89, 72, mic.shape, false),
            (89, nil, mic.shape, false),
            (89, 89, rate, false),
            (89, 89, mic.shape, true),
        ]
        for c in cases {
            for running in [true, false] {
                #expect(DeviceChange.microphoneReaction(opened: mic, desired: c.desired, unitDevice: c.unit, shape: c.shape, running: running, stalled: c.stalled) == .reopen)
            }
        }
    }

    @Test func 音が決めた秒数届かなければ途切れたとみなす() {
        #expect(DeviceChange.stalled(lastDelivery: 100, now: 100 + DeviceChange.stallSeconds - 0.1) == false)
        #expect(DeviceChange.stalled(lastDelivery: 100, now: 100 + DeviceChange.stallSeconds))
        #expect(DeviceChange.stalled(lastDelivery: 100, now: 99) == false)
    }

    @Test func 機器が変わったか失ったと知らせたあとだけ人に知らせる() {
        #expect(DeviceChange.announces(switchedDevice: true, lossAnnounced: false))
        #expect(DeviceChange.announces(switchedDevice: false, lossAnnounced: true))
        #expect(DeviceChange.announces(switchedDevice: false, lossAnnounced: false) == false)
    }
}
