import Foundation

/// ボットからの質問（AskUserQuestion の 1 問）。`claude -p` では答える人がいないので、ホスト（このパッケージを使うアプリ）が選ばせて答えを返す
public struct UserQuestion: Equatable, Sendable, Identifiable {
    public struct Option: Equatable, Sendable {
        public var label: String
        public var description: String

        public init(label: String, description: String = "") {
            self.label = label
            self.description = description
        }
    }

    public var question: String
    public var header: String
    public var options: [Option]
    public var multiSelect: Bool

    public var id: String { question }

    public init(question: String, header: String = "", options: [Option], multiSelect: Bool = false) {
        self.question = question
        self.header = header
        self.options = options
        self.multiSelect = multiSelect
    }
}

public enum UserQuestions {
    public static let toolName = "AskUserQuestion"

    /// AskUserQuestion の入力から質問を読む。AskUserQuestion でなければ nil。
    /// AskUserQuestion なのに形が読めなければ空（画面は「答えない」だけを出す。承認カードで答えの無いまま許可させない）
    public static func parse(toolName: String, input: [String: Any]) -> [UserQuestion]? {
        guard toolName == Self.toolName else { return nil }
        guard let raw = input["questions"] as? [[String: Any]], !raw.isEmpty else { return [] }
        var questions: [UserQuestion] = []
        for item in raw {
            guard let question = item["question"] as? String, !question.isEmpty else { return [] }
            var labels = Set<String>()
            let options = (item["options"] as? [[String: Any]] ?? []).compactMap { option -> UserQuestion.Option? in
                // 同じ名前の選択肢は 1 つにする（選んだものを名前で覚えるため）
                guard let label = option["label"] as? String, !label.isEmpty, labels.insert(label).inserted else { return nil }
                return UserQuestion.Option(label: label, description: option["description"] as? String ?? "")
            }
            questions.append(UserQuestion(
                question: question,
                header: item["header"] as? String ?? "",
                options: options,
                multiSelect: item["multiSelect"] as? Bool ?? false
            ))
        }
        // 同じ文の質問があると答えの鍵がぶつかる
        guard Set(questions.map(\.question)).count == questions.count else { return [] }
        return questions
    }
}
