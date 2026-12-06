import TranscriptDomain
import Testing

@Suite struct RecognitionLagTests {
    @Test func 件数と中央値と最大を出す() {
        #expect(RecognitionLag([3, 1, 2]) == RecognitionLag(count: 3, median: 2, max: 3))
        #expect(RecognitionLag([4, 1, 2, 3]) == RecognitionLag(count: 4, median: 2.5, max: 4))
    }

    @Test func 空や数でない値だけならnil() {
        #expect(RecognitionLag([]) == nil)
        #expect(RecognitionLag([.nan]) == nil)
    }
}
