@testable import MeetingEngine
import Testing

@Suite struct RecognitionBatchTests {
    @Test func 続いた音は決まった長さにまとめ残りは持っておく() {
        var b = RecognitionBatch(frames: 4, sampleRate: 4)
        #expect(b.add(start: 0, samples: [1, 2, 3]).isEmpty)
        #expect(b.add(start: 0.75, samples: [4, 5, 6]) == [TimedSamples(start: 0, samples: [1, 2, 3, 4])])
        #expect(b.flush() == TimedSamples(start: 1, samples: [5, 6]))
        #expect(b.flush() == nil)
    }

    @Test func 空きがあれば前の分をそこで流し新しい時刻から数える() {
        var b = RecognitionBatch(frames: 4, sampleRate: 4)
        #expect(b.add(start: 0, samples: [1, 2]).isEmpty)
        #expect(b.add(start: 2, samples: [3, 4, 5, 6]) == [
            TimedSamples(start: 0, samples: [1, 2]),
            TimedSamples(start: 2, samples: [3, 4, 5, 6]),
        ])
    }

    @Test func 長い音は何かたまりにも分ける() {
        var b = RecognitionBatch(frames: 2, sampleRate: 2)
        #expect(b.add(start: 0, samples: [1, 2, 3, 4, 5]) == [
            TimedSamples(start: 0, samples: [1, 2]),
            TimedSamples(start: 1, samples: [3, 4]),
        ])
        #expect(b.flush() == TimedSamples(start: 2, samples: [5]))
    }
}
