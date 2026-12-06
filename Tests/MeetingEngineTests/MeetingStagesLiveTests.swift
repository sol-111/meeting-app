import ClaudeCLIKit
import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HQ_LIVE"] == "1"))
struct MeetingStagesLiveTests {
    let temp: TempRoot
    let store: MeetingStore
    let resolved: ClaudeLocator.Resolved
    let startedAt = Date(timeIntervalSince1970: 1_795_064_400)

    static let chair = SpeakerLabel.me
    static let sato = SpeakerLabel(channel: .remote, number: 1)
    static let tanaka = SpeakerLabel(channel: .remote, number: 2)
    static let names = SpeakerNames([chair: "村本", sato: "佐藤", tanaka: "田中"])

    static let script: [(SpeakerLabel, String)] = [
        (chair, "では予約システムの定例を始めます。今日はリリース日、決済、見積もり、データ移行の四つです"),
        (chair, "まずリリース日です。先週の話では十二月の中旬という話でした"),
        (sato, "開発は予定どおり進んでいて、十二月十五日なら間に合います"),
        (tanaka, "テストも十二月十二日までに終えられる見込みです"),
        (chair, "では、リリース日は十二月十五日で決定とします。いいですか"),
        (sato, "はい、異論ありません"),
        (tanaka, "大丈夫です"),
        (chair, "次に決済です。候補は Stripe と PAY.JP でした"),
        (sato, "手数料はほぼ同じですが、Stripe のほうが定期課金の機能が揃っています"),
        (tanaka, "テストの環境も Stripe のほうが用意しやすいです"),
        (chair, "では決済は Stripe を採用します"),
        (chair, "三つ目、先方への見積もりです。誰が出しますか"),
        (sato, "私が出します。十二月五日の金曜までに先方へ送ります"),
        (chair, "佐藤さん、お願いします。金額の上限は前回の三百万円のままで"),
        (sato, "承知しました。三百万円の範囲で組みます"),
        (chair, "四つ目、テスト計画です"),
        (tanaka, "テスト計画は私が作ります。来週の水曜、十二月三日までに共有します"),
        (chair, "田中さん、よろしくお願いします"),
        (chair, "最後に旧システムからのデータ移行です"),
        (sato, "移行のスクリプトは書けますが、旧システムの項目の意味が分からないところがあります"),
        (tanaka, "先方の情報システム部に聞かないと決められないですね"),
        (chair, "移行を誰が担当するかは、先方に確認してから決めましょう。今日は持ち帰りです"),
        (sato, "先方の担当者の名前だけ、私から聞いておきます"),
        (chair, "お願いします。ほかに何かありますか"),
        (tanaka, "リリースの告知文はいつ出しますか"),
        (chair, "告知は来週の定例で決めましょう"),
        (sato, "了解です"),
        (chair, "では、決まったことの確認です。リリースは十二月十五日、決済は Stripe"),
        (chair, "見積もりは佐藤さんが十二月五日まで、テスト計画は田中さんが十二月三日まで"),
        (chair, "データ移行の担当は持ち帰り。以上で終わります。ありがとうございました"),
    ]

    static var utterances: [Utterance] {
        script.enumerated().map { index, line in
            Utterance(speaker: line.0, start: Double(index * 20), end: Double(index * 20 + 15), text: line.1)
        }
    }

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
        resolved = try ClaudeLocator.resolve()
    }

    var context: ClaudeContext {
        let resolved = resolved
        return ClaudeContext(
            resolveClaude: { (resolved.claudePath, resolved.environment) },
            homeDirectory: NSHomeDirectory(),
            process: AdvisorRunner.liveProcess
        )
    }

    func finishedMeeting(at date: Date, utterances: [Utterance] = MeetingStagesLiveTests.utterances) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: .web, tags: ["予約システム"]), at: date)
        meta.endedAt = date.addingTimeInterval(Double(utterances.count * 20))
        meta.finalize = .done
        meta.speakerNames = Self.names
        try store.save(meta)
        try store.write(Data(try utterances.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        return meta
    }

    static func report(_ stage: String, cost: Double) {
        FileHandle.standardOutput.write(Data("[live] \(stage) cost=\(cost)\n".utf8))
    }

    @Test(.timeLimit(.minutes(6)))
    func 質問の段が会議1件の問いに根拠の行つきで答える() async throws {
        let meta = try finishedMeeting(at: startedAt)
        let chat = MeetingChatEngine(store: store, context: context)
        let turn = try await chat.ask(meta.id, question: "先方への見積もりは誰が、いつまでに送りますか？")

        #expect(turn.answer.isEmpty == false)
        #expect(turn.answer.contains("佐藤"), "答え: \(turn.answer)")
        #expect(LiveDateMatch.mentionsDecember(turn.answer, day: 5), "答え: \(turn.answer)")
        let lines = turn.refs.compactMap(\.line)
        #expect(lines.isEmpty == false)
        #expect(lines.allSatisfy { (1...Self.script.count).contains($0) })
        #expect(lines.contains(13), "根拠: \(lines)")
        #expect(turn.costUSD > 0 && turn.costUSD <= AdvisorStage.chat.spec.maxBudgetUSD)
        #expect(try store.meta(meta.id).costUSD == turn.costUSD)
        #expect(await chat.history(meta.id).map(\.answer) == [turn.answer])
        Self.report("chat(meeting)", cost: turn.costUSD)
    }

    @Test(.timeLimit(.minutes(4)))
    func 会議中の質問の段が録音中の文字起こしに根拠の行つきで答える() async throws {
        var meta = try store.create(setup: MeetingSetup(scene: .web, tags: ["予約システム"]), at: startedAt)
        meta.speakerNames = Self.names
        try store.save(meta)
        let live = Array(Self.utterances.prefix(18))
        let chat = MeetingChatEngine(store: store, context: context)
        let turn = try await chat.askLive(
            meta.id, question: "先方への見積もりは誰が、いつまでに送りますか？", material: LiveChatMaterial(meta: meta, utterances: live)
        )

        #expect(turn.answer.contains("佐藤"), "答え: \(turn.answer)")
        #expect(LiveDateMatch.mentionsDecember(turn.answer, day: 5), "答え: \(turn.answer)")
        let lines = turn.refs.compactMap(\.line)
        #expect(lines.isEmpty == false)
        #expect(lines.allSatisfy { (1...live.count).contains($0) })
        #expect(lines.contains(13), "根拠: \(lines)")
        #expect(turn.refs.allSatisfy { $0.basis == .liveArrival })
        #expect(turn.costUSD > 0 && turn.costUSD <= AdvisorStage.liveChat.spec.maxBudgetUSD)
        #expect(try store.meta(meta.id).costUSD == turn.costUSD)
        Self.report("liveChat", cost: turn.costUSD)
    }
}
