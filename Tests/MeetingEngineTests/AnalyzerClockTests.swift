@testable import MeetingEngine
import Testing

@Suite struct AnalyzerClockTests {
    @Test func 続いた音は録音の位置のまま置く() {
        var clock = AnalyzerClock(sampleRate: 16000)
        #expect(clock.place(startSeconds: 0, frames: 1600) == 0)
        #expect(clock.place(startSeconds: 0.1, frames: 1600) == 1600)
        #expect(clock.overlaps == 0)
    }

    @Test func 変換で長くなり前と重なる音は前の終わりにそろえる() {
        var clock = AnalyzerClock(sampleRate: 16000)
        #expect(clock.place(startSeconds: 0, frames: 1700) == 0)
        #expect(clock.place(startSeconds: 0.1, frames: 1500) == 1700)
        #expect(clock.place(startSeconds: 0.2, frames: 1600) == 3200)
        #expect(clock.overlaps == 1)
    }

    @Test func 空きはそのまま空け手前に戻らない() {
        var clock = AnalyzerClock(sampleRate: 16000)
        #expect(clock.place(startSeconds: 0, frames: 1600) == 0)
        #expect(clock.place(startSeconds: 2, frames: 1600) == 32000)
        #expect(clock.place(startSeconds: 1, frames: 1600) == 33600)
        #expect(clock.overlaps == 1)
    }

    @Test func 認識の形式の周波数で数える() {
        var clock = AnalyzerClock(sampleRate: 48000)
        #expect(clock.timescale == 48000)
        #expect(clock.place(startSeconds: 0.5, frames: 100) == 24000)
    }

    @Test func 秒で渡しても標本の番号が丸めで手前に戻らない() {
        // CMTime(seconds:preferredTimescale:) は k = 65151 で k - 1 を返した（実機で認識が止まった原因）
        var clock = AnalyzerClock(sampleRate: 16000)
        var k: Int64 = 0
        for _ in 0..<2_000 {
            let frames: Int64 = 1_600 + (k % 7)
            #expect(clock.place(startSeconds: Double(k) / 16000, frames: frames) == k)
            k += frames
        }
        #expect(clock.overlaps == 0)
        var fresh = AnalyzerClock(sampleRate: 16000)
        #expect(fresh.place(startSeconds: 65151.0 / 16000, frames: 1) == 65151)
    }
}
