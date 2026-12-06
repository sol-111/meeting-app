import Foundation

/// MCP のサーバの 1 行ごとの応答（標準入出力。1 行 1 つの JSON-RPC）。ツールだけを出す。HQ を知らない（カンバンと会議のサーバが使う）。
/// 2026-07-28 版の `server/discover` には「知らないメソッド」を返し、クライアントに前の版の `initialize` で話してもらう
/// （docs/decisions/2026-11-26_kanban.md「MCP」）
public enum MCPServer {
    /// 受け付ける版（クライアントが送った版がこの中にあれば、そのまま返す）
    public static let supportedVersions = ["2025-11-25", "2025-06-18"]

    /// `initialize` で名乗る名前と版と、クライアントに渡す使い方（無ければ出さない）
    public struct Info: Equatable, Sendable {
        public var name: String
        public var version: String
        public var instructions: String?

        public init(name: String, version: String, instructions: String? = nil) {
            self.name = name
            self.version = version
            self.instructions = instructions
        }
    }

    /// ツールを呼ぶ口。結果の文と、失敗したか
    public typealias CallTool = (_ name: String, _ arguments: JSONValue) async -> (text: String, isError: Bool)

    /// 1 行を受け取り、返す 1 行（改行は含まない）。通知なら nil
    public static func respond(to line: String, server: Info, tools: [JSONValue], call: CallTool) async -> String? {
        let request: JSONValue
        do {
            request = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
        } catch {
            return encode(error: -32700, "JSON を読めません", id: .null)
        }
        guard case .object = request else { return encode(error: -32600, "要求は 1 つのオブジェクトにしてください", id: .null) }
        guard let method = request["method"]?.string else {
            // クライアントからの応答（result・error）には返さない
            guard request["result"] == nil, request["error"] == nil else { return nil }
            return request["id"].map { encode(error: -32600, "method がありません", id: $0) }
        }
        // id の無いものは通知（notifications/initialized など）。返さない
        guard let id = request["id"], id != .null else { return nil }
        let params = request["params"] ?? .object([:])
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            var result: [String: JSONValue] = [
                "protocolVersion": .string(supportedVersions.contains(asked) ? asked : supportedVersions[0]),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string(server.name), "version": .string(server.version)]),
            ]
            if let instructions = server.instructions { result["instructions"] = .string(instructions) }
            return encode(result: .object(result), id: id)
        case "ping":
            return encode(result: .object([:]), id: id)
        case "tools/list":
            return encode(result: .object(["tools": .array(tools)]), id: id)
        case "tools/call":
            guard let name = params["name"]?.string else { return encode(error: -32602, "name がありません", id: id) }
            guard tools.contains(where: { $0["name"]?.string == name }) else { return encode(error: -32602, "知らないツールです: \(name)", id: id) }
            let (text, isError) = await call(name, params["arguments"] ?? .object([:]))
            return encode(result: .object([
                "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
                "isError": .bool(isError),
            ]), id: id)
        default:
            return encode(error: -32601, "知らないメソッドです: \(method)", id: id)
        }
    }

    static func encode(result: JSONValue, id: JSONValue) -> String {
        line(.object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
    }

    static func encode(error code: Int, _ message: String, id: JSONValue) -> String {
        line(.object(["jsonrpc": .string("2.0"), "id": id, "error": .object(["code": .number(Double(code)), "message": .string(message)])]))
    }

    /// 1 行の JSON（整形しない。文字列の中の改行は \n になる）
    public static func line(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        } catch {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"応答を書けません"}}"#
        }
    }
}
