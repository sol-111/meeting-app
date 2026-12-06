import Foundation
import TranscriptDomain

/// 設定の窓に出す、覚えた自分の声のようす（数だけ）
public struct VoiceStatus: Equatable, Sendable {
    public var enabled: Bool
    /// 覚えた回数（会議と「自分の声を覚える」）。0 なら覚えていない
    public var meetings: Int
    public var seconds: Double
    public var updatedAt: Date?

    public init(enabled: Bool = true, meetings: Int = 0, seconds: Double = 0, updatedAt: Date? = nil) {
        self.enabled = enabled
        self.meetings = meetings
        self.seconds = seconds
        self.updatedAt = updatedAt
    }

    public init(_ profile: VoiceProfile) {
        self.init(enabled: profile.enabled, meetings: profile.voice?.meetings ?? 0, seconds: profile.voice?.seconds ?? 0, updatedAt: profile.voice?.updatedAt)
    }

    public var learned: Bool { meetings > 0 }
}

public enum VoiceEnrollFailure: Error, Equatable, Sendable {
    /// 録音中・音を確かめている・ほかの会議の確定版を作っている
    case busy
    case microphone
    /// 声が短い・小さい
    case tooQuiet
    case modelsMissing
    case failed
}

/// 「自分の声を覚える」で録った音から、声のある区間を選ぶ
public enum VoiceEnrollment {
    public static let seconds: TimeInterval = 20
    public static let windowSeconds = 4.0
    /// これより小さい窓は声が無いとみなす（dBFS）
    public static let silenceDBFS = -45.0
    public static let sampleRate = 16_000.0

    public static func spans(_ samples: [Float], sampleRate: Double = sampleRate) -> [TimeSpan] {
        let window = Int(windowSeconds * sampleRate)
        guard window > 0, samples.count >= window / 2 else { return [] }
        var result: [TimeSpan] = []
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + window)
            let slice = samples[start..<end]
            let rms = (slice.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, slice.count))).squareRoot()
            let dbfs = rms > 0 ? 20 * log10(rms) : -.infinity
            if dbfs > silenceDBFS {
                result.append(TimeSpan(start: Double(start) / sampleRate, end: Double(end) / sampleRate))
            }
            start = end
        }
        return result
    }

    /// 16 kHz にする。整数倍で下げるときは平均（折り返しを抑える）、ほかは直線で補う
    public static func resample(_ samples: [Float], from rate: Double, to target: Double = sampleRate) -> [Float] {
        guard rate > 0, target > 0, !samples.isEmpty else { return [] }
        if rate == target { return samples }
        let ratio = rate / target
        if ratio >= 1, ratio.rounded() == ratio {
            let step = Int(ratio)
            return stride(from: 0, to: samples.count - step + 1, by: step).map { i in
                samples[i..<(i + step)].reduce(0, +) / Float(step)
            }
        }
        let count = Int(Double(samples.count) / ratio)
        return (0..<count).map { i in
            let x = Double(i) * ratio
            let lo = min(samples.count - 1, Int(x))
            let hi = min(samples.count - 1, lo + 1)
            let t = Float(x - Double(lo))
            return samples[lo] * (1 - t) + samples[hi] * t
        }
    }
}

public enum VoiceEnrollEvent: Equatable, Sendable {
    case progress(Double)
    case finished(Result<VoiceStatus, VoiceEnrollFailure>)
}
