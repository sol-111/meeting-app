@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
import Synchronization

/// 音を確かめる間に、経路ごとに届いたフレームと大きさを数える
final class SoundProbe: Sendable {
    private struct Counts: Sendable {
        var frames = 0
        var sampleRate = 0.0
        var peak: Float?
    }

    private let counts = Mutex(Counts())
    private let status = Mutex<MicrophoneStatus?>(nil)

    func add(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let level = Self.dbfs(buffer)
        counts.withLock { c in
            c.frames += frames
            c.sampleRate = buffer.format.sampleRate
            if let level { c.peak = max(c.peak ?? level, level) }
        }
    }

    func note(_ event: AudioSourceEvent) {
        if case let .microphone(value) = event { status.withLock { $0 = value } }
    }

    var track: SoundCheck.Track {
        counts.withLock { SoundCheck.Track(frames: $0.frames, sampleRate: $0.sampleRate, peakDBFS: $0.peak) }
    }

    var microphone: MicrophoneStatus? { status.withLock { $0 } }

    private static func dbfs(_ buffer: AVAudioPCMBuffer) -> Float? {
        guard let data = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength)
        let samples = UnsafeBufferPointer(start: data[0], count: frames)
        let squares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return AudioLevel.dbfs(rms: (squares / Float(frames)).squareRoot())
    }
}
