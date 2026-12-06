import Foundation
@testable import MCPKit
import Testing

private let server = MCPServer.Info(name: "test-server", version: "9.9.9")
private let tools = [
    MCPTool.define("alpha", "読む", ["x": MCPTool.property("integer", "数")], required: ["x"], readOnly: true),
    MCPTool.define("beta", "書く", ["kind": MCPTool.choice(["a", "b"], "種類")]),
]

@Suite struct MCPServerTests {
    func reply(_ line: String, server info: MCPServer.Info = server, call: MCPServer.CallTool = { _, _ in ("ok", false) }) async throws -> JSONValue {
        let text = try #require(await MCPServer.respond(to: line, server: info, tools: tools, call: call))
        #expect(text.contains("\n") == false)
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    @Test func 新しい版の探りには知らないメソッドを返し前の版で話す() async throws {
        let discover = try await reply(#"{"jsonrpc":"2.0","id":0,"method":"server/discover","params":{}}"#)
        #expect(discover["error"]?["code"] == .number(-32601))
        #expect(discover["id"] == .number(0))
        let initialize = try await reply(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        #expect(initialize["result"]?["protocolVersion"]?.string == "2025-06-18")
        #expect(initialize["result"]?["capabilities"]?["tools"] == .object([:]))
        #expect(initialize["result"]?["serverInfo"] == .object(["name": .string("test-server"), "version": .string("9.9.9")]))
        #expect(initialize["result"]?["instructions"] == nil)
        let unknown = try await reply(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect(unknown["result"]?["protocolVersion"]?.string == MCPServer.supportedVersions[0])
        #expect(unknown["id"]?.string == "a")
    }

    @Test func 使い方を渡すサーバはinitializeで返す() async throws {
        let info = MCPServer.Info(name: "s", version: "1", instructions: "読むだけ")
        let initialize = try await reply(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#, server: info)
        #expect(initialize["result"]?["instructions"]?.string == "読むだけ")
    }

    @Test func 通知には返さず壊れた行には誤りを返す() async throws {
        #expect(await MCPServer.respond(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, server: server, tools: [], call: { _, _ in ("", false) }) == nil)
        #expect(try await reply("{壊れた")["error"]?["code"] == .number(-32700))
        #expect(try await reply(#"{"jsonrpc":"2.0","id":3}"#)["error"]?["code"] == .number(-32600))
        #expect(await MCPServer.respond(to: #"{"jsonrpc":"2.0"}"#, server: server, tools: [], call: { _, _ in ("", false) }) == nil)
        #expect(try await reply(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#)["result"] == .object([:]))
    }

    @Test func ツールの一覧と呼び出し() async throws {
        let list = try await reply(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        guard case let .array(listed)? = list["result"]?["tools"] else { Issue.record("tools が無い"); return }
        #expect(listed.compactMap { $0["name"]?.string } == ["alpha", "beta"])
        #expect(listed.allSatisfy { $0["inputSchema"]?["type"]?.string == "object" })
        #expect(listed.first?["annotations"]?["readOnlyHint"] == .bool(true))
        #expect(listed.last?["annotations"] == nil)
        #expect(listed.last?["inputSchema"]?["properties"]?["kind"]?["enum"] == .array([.string("a"), .string("b")]))
        let called = try await reply(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"alpha","arguments":{"x":1}}}"#) { name, args in
            ("\(name) \(args["x"] == .number(1))\n2 行目", true)
        }
        #expect(called["result"]?["isError"] == .bool(true))
        guard case let .array(content)? = called["result"]?["content"] else { Issue.record("content が無い"); return }
        #expect(content.first?["text"]?.string == "alpha true\n2 行目")
        #expect(try await reply(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"rm_rf"}}"#)["error"]?["code"] == .number(-32602))
        #expect(try await reply(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{}}"#)["error"]?["code"] == .number(-32602))
    }

    @Test func オブジェクトでない行とクライアントの応答() async throws {
        #expect(try await reply("[1,2]")["error"]?["code"] == .number(-32600))
        #expect(try await reply("3")["id"] == .null)
        #expect(await MCPServer.respond(to: #"{"jsonrpc":"2.0","id":9,"result":{}}"#, server: server, tools: [], call: { _, _ in ("", false) }) == nil)
        #expect(MCPServer.supportedVersions.contains("2025-03-26") == false)
    }

    @Test func 壊れた行でも落ちない() async {
        let pieces = ["{", "}", "[", "]", ",", ":", "\"jsonrpc\"", "\"2.0\"", "\"id\"", "1", "null", "\"method\"", "\"initialize\"", "\"tools/call\"", "\"params\"", "\"name\"", "\"alpha\"", "\"arguments\"", "\"😀\"", "1e309", "-0"]
        for seed in 0 ..< UInt64(Randomized.rounds) {
            var random = SeededRandom(seed: Randomized.seed(default: 5 << 40) &+ seed)
            let line = (0 ..< Int.random(in: 0 ... 30, using: &random)).compactMap { _ in pieces.randomElement(using: &random) }.joined()
            if let reply = await MCPServer.respond(to: line, server: server, tools: tools, call: { _, _ in ("", false) }) {
                #expect(reply.contains("\n") == false, "seed \(seed)")
                #expect((try? JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))) != nil, "seed \(seed)")
            }
        }
    }

    @Test func JSONの値の読み書き() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":[1,2.5,true,null,"x"]}"#.utf8))
        #expect(value["a"] == .array([.number(1), .number(2.5), .bool(true), .null, .string("x")]))
        #expect(String(decoding: try JSONEncoder().encode(value), as: UTF8.self) == #"{"a":[1,2.5,true,null,"x"]}"#)
        #expect(MCPServer.line(.object(["b": .string("x/y\n"), "a": .number(1)])) == #"{"a":1,"b":"x/y\n"}"#)
        #expect(JSONValue.array([.string("a"), .number(1)]).strings == nil)
        #expect(JSONValue.string("a")["x"] == nil)
        #expect(JSONValue.number(1).bool == nil)
    }
}
