import ClaudeCLIDomain
import Foundation

/// アプリから `claude` の標準入力へ送る行。
public enum ControlMessages {
    public static func initialize(requestID: String) -> Data {
        line(["type": "control_request", "request_id": requestID, "request": ["subtype": "initialize"]])
    }

    public static func mcpStatus(requestID: String) -> Data {
        line(["type": "control_request", "request_id": requestID, "request": ["subtype": "mcp_status"]])
    }

    public static func setModel(_ model: String, requestID: String) -> Data {
        line(["type": "control_request", "request_id": requestID, "request": ["subtype": "set_model", "model": model]])
    }

    public static func setPermissionMode(_ mode: String, requestID: String) -> Data {
        line(["type": "control_request", "request_id": requestID, "request": ["subtype": "set_permission_mode", "mode": mode]])
    }

    public static func interrupt(requestID: String) -> Data {
        line(["type": "control_request", "request_id": requestID, "request": ["subtype": "interrupt"]])
    }

    public static func userMessage(_ text: String) -> Data {
        line(["type": "user", "message": ["role": "user", "content": text]])
    }

    /// 画像を添えた依頼。画像を先に、文を後に並べる
    public static func userMessage(_ text: String, images: [ImageAttachment]) -> Data {
        guard !images.isEmpty else { return userMessage(text) }
        var content: [[String: Any]] = images.map { image in
            ["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data.base64EncodedString()]]
        }
        if !text.isEmpty { content.append(["type": "text", "text": text]) }
        return line(["type": "user", "message": ["role": "user", "content": content]])
    }

    /// 承認要求への応答。allow のときは元の入力を `updatedInput` にそのまま返す（返さないと CLI が入力を失う）。
    /// 元の入力が読めなければ投げる（空の入力で許可を返して、別の中身で実行させない）
    public static func approvalResponse(requestID: String, decision: ApprovalDecision, originalInput: Data?) throws -> Data {
        let response: [String: Any]
        switch decision {
        case .allow:
            response = ["behavior": "allow", "updatedInput": try readInput(originalInput)]
        case let .allowAlways(rule):
            // 今のセッションにだけ足す。次の起動から効かせるのは、規則を設定のファイルに書く側（呼び出し側）の仕事
            var ruleObject: [String: Any] = ["toolName": rule.toolName]
            if let content = rule.ruleContent { ruleObject["ruleContent"] = content }
            response = [
                "behavior": "allow",
                "updatedInput": try readInput(originalInput),
                "updatedPermissions": [[
                    "type": "addRules",
                    "rules": [ruleObject],
                    "behavior": "allow",
                    "destination": "session",
                ]],
            ]
        case let .answer(answers):
            // 答えは元の入力の answers に入れて返す（CLI はそれをユーザーの答えとして受け取る）
            guard var input = try readInput(originalInput) as? [String: Any] else {
                throw ClaudeCLIError("質問の入力を読めませんでした")
            }
            input["answers"] = answers
            response = ["behavior": "allow", "updatedInput": input]
        case let .deny(reason):
            response = ["behavior": "deny", "message": reason]
        }
        return line([
            "type": "control_response",
            "response": ["subtype": "success", "request_id": requestID, "response": response],
        ])
    }

    private static func readInput(_ originalInput: Data?) throws -> Any {
        guard let originalInput, let input = try? JSONSerialization.jsonObject(with: originalInput), input is [String: Any] else {
            throw ClaudeCLIError("承認する操作の入力を読めませんでした。拒否だけできます", detail: String(decoding: (originalInput ?? Data()).prefix(200), as: UTF8.self))
        }
        return input
    }

    private static func line(_ object: [String: Any]) -> Data {
        // 中身はすべて自前で組んだ String / 辞書なので失敗しない。失敗したら空行にせず落とす
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            preconditionFailure("ControlMessages: JSON にできない値を組んだ")
        }
        data.append(UInt8(ascii: "\n"))
        return data
    }
}
