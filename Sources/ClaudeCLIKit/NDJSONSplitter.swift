import Foundation

/// パイプから届くバイト列を改行で区切る。行の途中で切れたチャンクは次の append まで持ち越す。
public struct NDJSONSplitter: Sendable {
    private var buffer = Data()
    private static let newline = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")

    public init() {}

    public mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var lines: [Data] = []
        while let index = buffer.firstIndex(of: Self.newline) {
            var line = Data(buffer[buffer.startIndex..<index])
            buffer = Data(buffer[buffer.index(after: index)...])
            if line.last == Self.carriageReturn { line.removeLast() }
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }

    /// 終了時に残った改行なしの末尾。行と同じく、末尾の CR を 1 つ落とし、空なら nil
    public mutating func flush() -> Data? {
        defer { buffer = Data() }
        var line = buffer
        if line.last == Self.carriageReturn { line.removeLast() }
        return line.isEmpty ? nil : line
    }
}
