import Foundation

/// `tools/list` に出すツールの形（名前・説明・引数の JSON Schema）
public enum MCPTool {
    /// `readOnly` なら、書き換えないことをクライアントに知らせる（`annotations.readOnlyHint`）
    public static func define(_ name: String, _ description: String, _ properties: [String: JSONValue], required: [String] = [], readOnly: Bool = false) -> JSONValue {
        var tool: [String: JSONValue] = [
            "name": .string(name),
            "description": .string(description),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object(properties),
                "required": .array(required.map(JSONValue.string)),
            ]),
        ]
        if readOnly {
            tool["annotations"] = .object(["readOnlyHint": .bool(true), "destructiveHint": .bool(false), "idempotentHint": .bool(true), "openWorldHint": .bool(false)])
        }
        return .object(tool)
    }

    public static func property(_ type: String, _ description: String) -> JSONValue {
        .object(["type": .string(type), "description": .string(description)])
    }

    public static func choice(_ values: [String], _ description: String) -> JSONValue {
        .object(["type": .string("string"), "enum": .array(values.map(JSONValue.string)), "description": .string(description)])
    }
}
