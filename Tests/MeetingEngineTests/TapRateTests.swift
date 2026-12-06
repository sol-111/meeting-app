@preconcurrency import AVFAudio
@testable import MeetingEngine
import Testing

@Suite struct TapRateTests {
    let temp: TempRoot

    init() throws {
        temp = try TempRoot()
    }

    @Test func tapの形式でなく機器の周波数で届く() {
        #expect(TapRate.delivered(tap: 48_000, device: 16_000) == 16_000)
        #expect(TapRate.delivered(tap: 48_000, device: 48_000) == 48_000)
        #expect(TapRate.delivered(tap: 48_000, device: nil) == 48_000)
        #expect(TapRate.delivered(tap: 48_000, device: 0) == 48_000)
    }

    @Test(arguments: [
        DeviceFeed(sampleRate: 48_000, labeledRate: 48_000, channels: 1, frames: 640),
        DeviceFeed(sampleRate: 48_000, labeledRate: 48_000, channels: 1, frames: 512),
        DeviceFeed(sampleRate: 16_000, labeledRate: 16_000, channels: 2, frames: 160),
        DeviceFeed(sampleRate: 48_000, labeledRate: 48_000, channels: 2, frames: 480),
    ])
    func 届いた周波数で読めば認識へ渡す音は穴なく続く(feed: DeviceFeed) async throws {
        let chunks = try await recognitionChunks(feed)
        #expect(ChannelRecorderTests.isContiguous(chunks))
        let samples = chunks.reduce(0) { $0 + $1.samples.count }
        #expect(abs(Double(samples) / ChannelRecorder.sampleRate - feed.seconds) < 0.05, "\(samples)")
    }

    @Test func 十六kHzで届く音を四十八kHzと読むと認識へ渡す音が三分の一になり穴だらけになる() async throws {
        let chunks = try await recognitionChunks(DeviceFeed(sampleRate: 16_000, labeledRate: 48_000, channels: 2, frames: 160))
        #expect(ChannelRecorderTests.isContiguous(chunks) == false)
        let samples = chunks.reduce(0) { $0 + $1.samples.count }
        #expect(Double(samples) / ChannelRecorder.sampleRate < 1.0)
    }

    private func recognitionChunks(_ feed: DeviceFeed) async throws -> [TimedSamples] {
        let recorder = try ChannelRecorder(track: .remote, fileURL: temp.url.appendingPathComponent("audio-remote.caf"))
        let chunks = Task {
            var got: [TimedSamples] = []
            for await chunk in recorder.recognition { got.append(chunk) }
            return got
        }
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: feed.labeledRate, channels: feed.channels, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: feed.frames))
        buffer.frameLength = feed.frames
        let data = try #require(buffer.floatChannelData)
        for channel in 0..<Int(feed.channels) {
            data[channel].update(repeating: 0.1, count: Int(feed.frames))
        }
        let step = Double(feed.frames) / feed.sampleRate
        for index in 0..<feed.buffers {
            recorder.append(buffer, startSeconds: Double(index) * step)
        }
        recorder.close()
        return await chunks.value
    }
}

struct DeviceFeed: Sendable, CustomTestStringConvertible {
    var sampleRate: Double
    var labeledRate: Double
    var channels: AVAudioChannelCount
    var frames: AVAudioFrameCount
    var seconds = 3.0

    var buffers: Int { Int((seconds * sampleRate / Double(frames)).rounded()) }
    var testDescription: String { "\(Int(sampleRate)) Hz（\(Int(labeledRate)) Hz と読む）・\(channels) ch・\(frames) frames" }
}
