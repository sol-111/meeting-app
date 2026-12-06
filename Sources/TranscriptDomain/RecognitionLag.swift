public struct RecognitionLag: Equatable, Sendable {
    public var count: Int
    public var median: Double
    public var max: Double

    public init(count: Int, median: Double, max: Double) {
        self.count = count
        self.median = median
        self.max = max
    }

    public init?(_ lags: [Double]) {
        let sorted = lags.filter(\.isFinite).sorted()
        guard let last = sorted.last else { return nil }
        count = sorted.count
        let mid = sorted.count / 2
        median = sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
        max = last
    }
}
