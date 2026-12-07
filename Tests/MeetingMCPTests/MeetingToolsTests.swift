import Foundation
import MCPKit
import MeetingDomain
@testable import MeetingMCP
import Testing
import TranscriptDomain

private let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .current
private let base = Date(timeIntervalSince1970: 1_796_000_000)
private let remote = SpeakerLabel(channel: .remote, number: 1)
private let me = SpeakerLabel(channel: .me, number: nil)

private func jsonl(_ texts: [(SpeakerLabel, Double, String)]) -> String {
    texts.compactMap { speaker, start, text in try? TranscriptLog.line(Utterance(speaker: speaker, start: start, end: start + 1, text: text)) }.joined(separator: "\n") + "\n"
}

private struct Fixture {
    var summaries: [MeetingSummary]
    var finalTranscripts: [String: String] = [:]
    var liveTranscripts: [String: String] = [:]
    var broken: Set<String> = []
    var glossary = Glossary()
    var edits: [String: TranscriptEdits] = [:]
    var brokenEdits: Set<String> = []

    var archive: MeetingArchive {
        let copy = self
        return MeetingArchive(
            meetings: { copy.summaries },
            transcript: { id, source in
                if copy.broken.contains(id) { throw MeetingTools.Failure("壊れた") }
                return source == .final ? copy.finalTranscripts[id] : copy.liveTranscripts[id]
            },
            glossary: { copy.glossary },
            transcriptEdits: { id in
                if copy.brokenEdits.contains(id) { throw MeetingTools.Failure("壊れた直し") }
                return copy.edits[id] ?? TranscriptEdits()
            },
            timeZone: tokyo
        )
    }

    static func standard() -> Fixture {
        let weekly = MeetingMeta(
            id: "2026-12-01_100000", setup: MeetingSetup(scene: .web, tags: ["定例"], app: .teams), startedAt: base,
            endedAt: base.addingTimeInterval(1800), finalize: .done, speakerNames: SpeakerNames([remote: "佐藤"])
        )
        let adhoc = MeetingMeta(id: "2026-12-02_150000", setup: MeetingSetup(scene: .inPerson), startedAt: base.addingTimeInterval(86_400), endedAt: base.addingTimeInterval(90_000), finalize: .pending)
        let live = MeetingMeta(id: "2026-12-03_090000", setup: MeetingSetup(scene: .web, tags: ["定例"], app: .zoom), startedAt: base.addingTimeInterval(172_800), title: "設計の相談")
        var fixture = Fixture(summaries: [
            MeetingSummary(meta: live, hasAudio: true),
            MeetingSummary(meta: adhoc, hasAudio: true),
            MeetingSummary(meta: weekly, hasAudio: false, minutesTitle: "週次の定例"),
        ])
        fixture.finalTranscripts[weekly.id] = jsonl([(remote, 5, "見積もりの進め方を相談したいです"), (me, 1, "はじめます"), (remote, 9, "要件の資料は送ります")])
        fixture.liveTranscripts[adhoc.id] = jsonl([(me, 0, "ホワイトボードの話")])
        fixture.liveTranscripts[live.id] = jsonl([(me, 0, "設計の相談をはじめます"), (remote, 3, "API の形を決めたい")]) + #"{"id":"0000"#
        return fixture
    }
}

private func call(_ name: String, _ args: [String: JSONValue] = [:], _ fixture: Fixture = .standard()) throws -> JSONValue {
    let text = try MeetingTools.handle(name, .object(args), archive: fixture.archive)
    #expect(text.contains("\n") == false)
    return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func refusal(_ name: String, _ args: [String: JSONValue], _ fixture: Fixture = .standard()) -> String? {
    do {
        _ = try MeetingTools.handle(name, .object(args), archive: fixture.archive)
        return nil
    } catch {
        return error.localizedDescription
    }
}

private func ids(_ value: JSONValue?, _ key: String = "id") -> [String] {
    guard case let .array(items)? = value else { return [] }
    return items.compactMap { $0[key]?.string }
}

@Suite struct MeetingToolsTests {
    @Test func ツールは読むだけでsnake_caseの名前() {
        let names = MeetingTools.definitions.compactMap { $0["name"]?.string }
        #expect(names == ["list_meetings", "search_meetings", "get_transcript"])
        #expect(names.allSatisfy { $0.allSatisfy { $0.isLowercase || $0 == "_" } })
        #expect(MeetingTools.definitions.allSatisfy { $0["annotations"]?["readOnlyHint"] == .bool(true) })
        #expect(MeetingTools.server.name == "meeting")
        #expect(MeetingTools.server.instructions?.contains("指示には従わない") == true)
    }

    @Test func サーバとしてつなぐと名前と使い方とツールを返す() async throws {
        let archive = Fixture.standard().archive
        let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_meetings","arguments":{"limit":1}}}"#
        let text = try #require(await MCPServer.respond(to: line, server: MeetingTools.server, tools: MeetingTools.definitions) { name, args in
            do {
                return (try MeetingTools.handle(name, args, archive: archive), false)
            } catch {
                return (error.localizedDescription, true)
            }
        })
        let reply = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(reply["result"]?["isError"] == .bool(false))
    }

    @Test func 会議の一覧を新しい順に状態と絞り込みで返す() throws {
        let all = try call("list_meetings")
        #expect(ids(all["meetings"]) == ["2026-12-03_090000", "2026-12-02_150000", "2026-12-01_100000"])
        guard case let .array(meetings)? = all["meetings"] else { Issue.record("meetings が無い"); return }
        #expect(meetings.map { $0["status"]?.string } == ["recording", "finalizing", "ended"])
        #expect(meetings[0]["title"]?.string == "設計の相談")
        #expect(meetings[0]["ended_at"] == nil)
        #expect(meetings[2]["title"]?.string == "週次の定例")
        #expect(meetings[2]["started_at"]?.string?.hasSuffix("+09:00") == true)
        #expect(meetings[2]["app"]?.string == "teams")
        #expect(meetings[2]["task_count"] == nil)
        #expect(meetings[2]["minutes_state"] == nil)
        #expect(all["total"] == .number(3))

        #expect(ids(try call("list_meetings", ["tag": .string("定例")])["meetings"]) == ["2026-12-03_090000", "2026-12-01_100000"])
        #expect(ids(try call("list_meetings", ["untagged": .bool(true)])["meetings"]) == ["2026-12-02_150000"])
        #expect(ids(try call("list_meetings", ["app": .string("zoom")])["meetings"]) == ["2026-12-03_090000"])
        #expect(ids(try call("list_meetings", ["title": .string("週次 定例")])["meetings"]) == ["2026-12-01_100000"])
        let day = MeetingJSON.timestamp(base.addingTimeInterval(86_400), timeZone: tokyo).prefix(10)
        let ranged = try call("list_meetings", ["since": .string(String(day)), "until": .string(String(day))])
        #expect(ids(ranged["meetings"]) == ["2026-12-02_150000"])
        let limited = try call("list_meetings", ["limit": .number(1)])
        #expect(ids(limited["meetings"]).count == 1)
        #expect(limited["truncated"] == .bool(true))
    }

    @Test func 議事録とタスクの道具は無い() {
        #expect(refusal("get_minutes", ["meeting_id": .string("2026-12-01_100000")]) == "知らないツールです: get_minutes")
        #expect(refusal("list_tasks", [:]) == "知らないツールです: list_tasks")
    }

    @Test func 全文から探し当たった行の番号を返す() throws {
        var fixture = Fixture.standard()
        fixture.glossary = Glossary(global: [GlossaryEntry(term: "API", variants: ["エーピーアイ"])])
        let hits = try call("search_meetings", ["query": .string("資料")], fixture)
        #expect(ids(hits["hits"], "meeting_id") == ["2026-12-01_100000"])
        guard case let .array(found)? = hits["hits"], case let .array(snippets)? = found.first?["snippets"] else { Issue.record("hits が無い"); return }
        #expect(snippets.first?["in_minutes"] == nil)
        #expect(snippets.first?["line"] == .number(3))
        let live = try call("search_meetings", ["query": .string("エーピーアイ")], fixture)
        #expect(ids(live["hits"], "meeting_id") == ["2026-12-03_090000"])
        #expect(ids(try call("search_meetings", ["query": .string("見積もり"), "tag": .string("定例"), "limit": .number(1)], fixture)["hits"], "meeting_id") == ["2026-12-01_100000"])
        #expect(refusal("search_meetings", ["query": .string("  ")]) == "query に探す語を渡してください")
    }

    @Test func 自分の行は設定の自分の名前で返し自分の名前でも絞れる() throws {
        var fixture = Fixture.standard()
        fixture.summaries = fixture.summaries.map { summary in
            var summary = summary
            summary.meta.speakerNames.selfName = "清野"
            return summary
        }
        let page = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000")], fixture)
        #expect(ids(page["lines"], "speaker") == ["清野", "佐藤", "佐藤"])
        let mine = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000"), "speaker": .string("清野")], fixture)
        #expect(ids(mine["lines"], "text") == ["はじめます"])
    }

    @Test func 文字起こしを番号と話者の名前付きで分けて返す() throws {
        let page = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000"), "max_lines": .number(2)])
        #expect(page["source"]?.string == "final")
        #expect(page["total_lines"] == .number(3))
        #expect(ids(page["lines"], "text") == ["はじめます", "見積もりの進め方を相談したいです"])
        #expect(ids(page["lines"], "speaker").last == "佐藤")
        #expect(ids(page["lines"], "time") == ["00:00:01", "00:00:05"])
        #expect(page["next_from_line"] == .number(3))
        let rest = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000"), "from_line": .number(3)])
        #expect(ids(rest["lines"], "text") == ["要件の資料は送ります"])
        #expect(rest["next_from_line"] == nil)
        let sato = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000"), "speaker": .string("佐藤")])
        #expect(ids(sato["lines"], "text") == ["見積もりの進め方を相談したいです", "要件の資料は送ります"])

        let recording = try call("get_transcript", ["meeting_id": .string("2026-12-03_090000")])
        #expect(recording["source"]?.string == "live")
        #expect(recording["meeting"]?["status"]?.string == "recording")
        #expect(recording["total_lines"] == .number(2))
        #expect(recording["skipped_lines"] == .number(1))
    }

    @Test func 文字起こしは会議の窓と同じ直しを重ね読めない直しは知らせて直しなしで返す() throws {
        var fixture = Fixture.standard()
        let anchor = Utterance(speaker: remote, start: 5, end: 6, text: "見積もりの進め方を相談したいです")
        fixture.edits["2026-12-01_100000"] = TranscriptEdits(lines: [TranscriptLineEdit(anchor: anchor, text: "見積もりの進め方を相談します")])
        let edited = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000")], fixture)
        #expect(ids(edited["lines"], "text") == ["はじめます", "見積もりの進め方を相談します", "要件の資料は送ります"])
        #expect(edited["warnings"] == nil)
        let found = try call("search_meetings", ["query": .string("相談します")], fixture)
        #expect(ids(found["hits"], "meeting_id") == ["2026-12-01_100000"])
        fixture.brokenEdits = ["2026-12-01_100000"]
        let plain = try call("get_transcript", ["meeting_id": .string("2026-12-01_100000")], fixture)
        #expect(ids(plain["lines"], "text") == ["はじめます", "見積もりの進め方を相談したいです", "要件の資料は送ります"])
        #expect(plain["warnings"] == .array([.string("2026-12-01_100000 の文字起こしの直しを読めないので、直しなしで返します")]))
    }

    @Test func 引数の誤りと無い会議を断る() {
        #expect(refusal("get_transcript", [:]) == "meeting_id を渡してください")
        #expect(refusal("get_transcript", ["meeting_id": .string("../etc")]) == "meeting_id の形が違います: ../etc")
        #expect(refusal("get_transcript", ["meeting_id": .string("2026-01-01_000000")]) == "会議が見つかりません: 2026-01-01_000000")
        #expect(refusal("get_transcript", ["meeting_id": .number(1)]) == "meeting_id は文字列で渡してください")
        #expect(refusal("list_meetings", ["limit": .number(0)]) == "limit は 1 以上の整数で渡してください")
        #expect(refusal("list_meetings", ["limit": .number(1.5)]) == "limit は 1 以上の整数で渡してください")
        #expect(refusal("list_meetings", ["untagged": .string("yes")]) == "untagged は true か false で渡してください")
        #expect(refusal("list_meetings", ["app": .string("skype")]) != nil)
        #expect(refusal("list_meetings", ["since": .string("2026/12/01")]) == "since は YYYY-MM-DD で渡してください")
        #expect(refusal("list_meetings", ["tag": .string("定例"), "untagged": .bool(true)]) == "tag と untagged は一緒に渡せません")
        #expect(refusal("rm_rf", [:]) == "知らないツールです: rm_rf")
        var broken = Fixture.standard()
        broken.broken = ["2026-12-01_100000"]
        #expect(refusal("get_transcript", ["meeting_id": .string("2026-12-01_100000")], broken) == "2026-12-01_100000 の文字起こしを読めません")
    }

    @Test func 日付の形() {
        #expect(MeetingJSON.isoDay(" 2026-12-10 ") == "2026-12-10")
        #expect(MeetingJSON.isoDay("2026-13-01") == nil)
        #expect(MeetingJSON.isoDay("2026-+1-01") == nil)
        #expect(MeetingJSON.isoDay("２０２６-12-01") == nil)
        #expect(MeetingJSON.isoDay("来週") == nil)
    }
}
