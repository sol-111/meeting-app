@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
import Synchronization

/// 「自分の声を覚える」の間だけ、マイクの音（1 本目の経路）を貯める。覚えたら捨てる
final class VoiceCollector: Sendable {
    private struct Buffer: Sendable {
        var samples: [Float] = []
        var sampleRate = 0.0
    }

    /// 長すぎる録音を貯めない上限（秒）
    static let maxSeconds = 60.0
    private let buffer = Mutex(Buffer())

    func add(_ pcm: AVAudioPCMBuffer) {
        let frames = Int(pcm.frameLength)
        guard frames > 0, let data = pcm.floatChannelData else { return }
        let chunk = Array(UnsafeBufferPointer(start: data[0], count: frames))
        let rate = pcm.format.sampleRate
        buffer.withLock { b in
            if b.sampleRate == 0 { b.sampleRate = rate }
            guard b.sampleRate == rate, Double(b.samples.count) < Self.maxSeconds * rate else { return }
            b.samples += chunk
        }
    }

    func samples16k() -> [Float] {
        let b = buffer.withLock { $0 }
        return VoiceEnrollment.resample(b.samples, from: b.sampleRate)
    }
}
