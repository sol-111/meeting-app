@testable import ClaudeCLIKit
import Foundation
import Testing

@Suite struct NDJSONSplitterTests {
    func strings(_ lines: [Data]) -> [String] { lines.map { String(decoding: $0, as: UTF8.self) } }

    @Test func チャンクの途中で切れた行は次に持ち越す() {
        var s = NDJSONSplitter()
        #expect(strings(s.append(Data((#"{"a":1}"# + "\n" + #"{"b":"#).utf8))) == [#"{"a":1}"#])
        #expect(strings(s.append(Data("2}\n".utf8))) == [#"{"b":2}"#])
        #expect(s.flush() == nil)
    }

    @Test func 空行とCRLFを扱う() {
        var s = NDJSONSplitter()
        #expect(strings(s.append(Data("x\r\n\n\ny\n".utf8))) == ["x", "y"])
    }

    @Test func 改行の無い末尾はflushで返す() {
        var s = NDJSONSplitter()
        #expect(s.append(Data("tail".utf8)).isEmpty)
        #expect(s.flush().map { String(decoding: $0, as: UTF8.self) } == "tail")
        #expect(s.flush() == nil)
    }

    @Test func 改行の無い末尾も行と同じくCRを落とし空なら返さない() {
        var s = NDJSONSplitter()
        #expect(s.append(Data("tail\r".utf8)).isEmpty)
        #expect(s.flush().map { String(decoding: $0, as: UTF8.self) } == "tail")
        #expect(s.append(Data("\r".utf8)).isEmpty)
        #expect(s.flush() == nil)
    }

    @Test func 日本語の多バイト文字がチャンクで割れても壊れない() {
        var s = NDJSONSplitter()
        let bytes = Array("承認\n".utf8)
        #expect(s.append(Data(bytes[0..<2])).isEmpty)
        #expect(strings(s.append(Data(bytes[2...]))) == ["承認"])
    }
}
