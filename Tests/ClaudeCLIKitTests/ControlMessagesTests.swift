import ClaudeCLIDomain
@testable import ClaudeCLIKit
import Foundation
import Testing

@Suite struct ControlMessagesTests {
    func object(_ data: Data) throws -> [String: Any] {
        #expect(data.last == UInt8(ascii: "\n"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func 許可は元の入力をupdatedInputに返す() throws {
        let original = Data(#"{"command":"touch probe.txt"}"#.utf8)
        let o = try object(try ControlMessages.approvalResponse(requestID: "r1", decision: .allow, originalInput: original))
        #expect(o["type"] as? String == "control_response")
        let response = try #require(o["response"] as? [String: Any])
        #expect(response["request_id"] as? String == "r1")
        let inner = try #require(response["response"] as? [String: Any])
        #expect(inner["behavior"] as? String == "allow")
        #expect((inner["updatedInput"] as? [String: String])?["command"] == "touch probe.txt")
    }

    @Test func 常に許可は今のセッションにだけ規則を足す() throws {
        let original = Data(#"{"command":"touch probe.txt"}"#.utf8)
        let rule = PermissionRule(toolName: "Bash", ruleContent: "touch probe.txt")
        let o = try object(try ControlMessages.approvalResponse(requestID: "r1", decision: .allowAlways(rule), originalInput: original))
        let inner = try #require((o["response"] as? [String: Any])?["response"] as? [String: Any])
        #expect(inner["behavior"] as? String == "allow")
        #expect((inner["updatedInput"] as? [String: String])?["command"] == "touch probe.txt")
        let updates = try #require(inner["updatedPermissions"] as? [[String: Any]])
        #expect(updates.count == 1)
        #expect(updates[0]["type"] as? String == "addRules")
        #expect(updates[0]["destination"] as? String == "session")
        #expect(updates[0]["behavior"] as? String == "allow")
        #expect(updates[0]["rules"] as? [[String: String]] == [["toolName": "Bash", "ruleContent": "touch probe.txt"]])
    }

    @Test func MCPの状態を問い合わせる() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: ControlMessages.mcpStatus(requestID: "r9")) as? [String: Any])
        #expect(object["type"] as? String == "control_request")
        #expect(object["request_id"] as? String == "r9")
        #expect((object["request"] as? [String: Any])?["subtype"] as? String == "mcp_status")
    }

    @Test func モデルと権限モードを切り替える() throws {
        let model = try #require(try JSONSerialization.jsonObject(with: ControlMessages.setModel("haiku", requestID: "m")) as? [String: Any])
        #expect(model["request"] as? [String: String] == ["subtype": "set_model", "model": "haiku"])
        let mode = try #require(try JSONSerialization.jsonObject(with: ControlMessages.setPermissionMode("plan", requestID: "p")) as? [String: Any])
        #expect(mode["request"] as? [String: String] == ["subtype": "set_permission_mode", "mode": "plan"])
    }

    @Test func 画像は先に文は後に並べて送る() throws {
        let image = ImageAttachment(id: UUID(), name: "a.png", mediaType: "image/png", data: Data([1, 2, 3]))
        let object = try #require(try JSONSerialization.jsonObject(with: ControlMessages.userMessage("これは？", images: [image])) as? [String: Any])
        let content = try #require((object["message"] as? [String: Any])?["content"] as? [[String: Any]])
        #expect(content.count == 2)
        #expect(content[0]["type"] as? String == "image")
        #expect((content[0]["source"] as? [String: String]) == ["type": "base64", "media_type": "image/png", "data": "AQID"])
        #expect(content[1]["type"] as? String == "text")
        #expect(content[1]["text"] as? String == "これは？")
        // 画像が無ければこれまでどおり文字列で送る
        let plain = try #require(try JSONSerialization.jsonObject(with: ControlMessages.userMessage("hi", images: [])) as? [String: Any])
        #expect((plain["message"] as? [String: Any])?["content"] as? String == "hi")
    }

    @Test func 拒否は理由を返す() throws {
        let o = try object(try ControlMessages.approvalResponse(requestID: "r2", decision: .deny(reason: "だめ"), originalInput: Data("{}".utf8)))
        let inner = try #require((o["response"] as? [String: Any])?["response"] as? [String: Any])
        #expect(inner["behavior"] as? String == "deny")
        #expect(inner["message"] as? String == "だめ")
    }

    @Test func 入力が読めなければ許可を返さない() {
        #expect(throws: (any Error).self) {
            try ControlMessages.approvalResponse(requestID: "r", decision: .allow, originalInput: Data("not json".utf8))
        }
        #expect(throws: (any Error).self) {
            try ControlMessages.approvalResponse(requestID: "r", decision: .allow, originalInput: Data("[1]".utf8))
        }
        #expect(throws: (any Error).self) {
            try ControlMessages.approvalResponse(requestID: "r", decision: .allow, originalInput: nil)
        }
        // 拒否は入力が無くても返せる
        #expect(throws: Never.self) {
            try ControlMessages.approvalResponse(requestID: "r", decision: .deny(reason: "x"), originalInput: nil)
        }
    }

    @Test func 依頼とinitializeの形() throws {
        let user = try object(ControlMessages.userMessage("こんにちは"))
        #expect((user["message"] as? [String: String])?["content"] == "こんにちは")
        let initialize = try object(ControlMessages.initialize(requestID: "req_1"))
        #expect((initialize["request"] as? [String: String])?["subtype"] == "initialize")
    }
}
