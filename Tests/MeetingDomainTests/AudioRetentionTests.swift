import Foundation
import MeetingDomain
import Testing

@Suite struct AudioRetentionTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let day: TimeInterval = 24 * 3600

    func summary(_ id: String, ended: TimeInterval?, finalize: FinalizeState = .failed(.transcription), noticed: TimeInterval? = nil, audio: Bool = true) -> MeetingSummary {
        MeetingSummary(
            meta: MeetingMeta(
                id: id,
                setup: MeetingSetup(scene: .web),
                startedAt: t0,
                endedAt: ended.map { t0.addingTimeInterval($0) },
                finalize: finalize,
                audioNoticeAt: noticed.map { t0.addingTimeInterval($0) }
            ),
            hasAudio: audio
        )
    }

    @Test func 期限の1日前から案内し案内してから1日たって期限を過ぎたら消す() {
        let m = summary("a", ended: 0)
        // 5 日目: まだ何もしない
        #expect(AudioRetention.plan([m], now: t0.addingTimeInterval(5 * day)) == .init())
        // 6 日目: 初めて案内する（消すのは 7 日目）
        let sixth = AudioRetention.plan([m], now: t0.addingTimeInterval(6 * day))
        #expect(sixth == .init(expiring: ["a": t0.addingTimeInterval(7 * day)], newlyNoticed: ["a"]))
        // 案内済みで 7 日目を過ぎた: 消す
        let noticed = summary("a", ended: 0, noticed: 6 * day)
        #expect(AudioRetention.plan([noticed], now: t0.addingTimeInterval(7 * day)) == .init(delete: ["a"]))
        #expect(AudioRetention.plan([noticed], now: t0.addingTimeInterval(7 * day - 1)) == .init(expiring: ["a": t0.addingTimeInterval(7 * day)]))
    }

    @Test func 久しぶりに開いても案内せずには消さない() {
        let m = summary("a", ended: 0)
        let late = AudioRetention.plan([m], now: t0.addingTimeInterval(30 * day))
        #expect(late == .init(expiring: ["a": t0.addingTimeInterval(31 * day)], newlyNoticed: ["a"]))
        let noticed = summary("a", ended: 0, noticed: 30 * day)
        #expect(AudioRetention.plan([noticed], now: t0.addingTimeInterval(30.5 * day)).delete.isEmpty)
        #expect(AudioRetention.plan([noticed], now: t0.addingTimeInterval(31 * day)).delete == ["a"])
    }

    @Test func 済んだ会議と走っている会議と音声の無い会議と除く会議は対象にしない() {
        let now = t0.addingTimeInterval(30 * day)
        let meetings = [
            summary("done", ended: 0, finalize: .done),
            summary("running", ended: 0, finalize: .running),
            summary("noaudio", ended: 0, audio: false),
            summary("busy", ended: 0, finalize: .pending),
            summary("pending", ended: 0, finalize: .pending),
        ]
        #expect(AudioRetention.plan(meetings, now: now, excluding: ["busy"]).newlyNoticed == ["pending"])
    }

    @Test func 終わりの時刻が無ければ始まりから数える() {
        let crashed = summary("a", ended: nil)
        #expect(AudioRetention.plan([crashed], now: t0.addingTimeInterval(6 * day)).newlyNoticed == ["a"])
    }
}

@Suite struct ModelInstallProgressTests {
    @Test func 全体の進みを0から1で返す() {
        #expect(ModelInstallProgress.downloading(model: 1, models: 4, done: 0, total: 10).fraction == 0)
        #expect(ModelInstallProgress.downloading(model: 2, models: 4, done: 5, total: 10).fraction == 0.375)
        #expect(ModelInstallProgress.downloading(model: 4, models: 4, done: 10, total: 10).fraction == 1)
        #expect(ModelInstallProgress.downloading(model: 1, models: 0, done: 0, total: 0).fraction == 0)
        #expect(ModelInstallProgress.downloading(model: 1, models: 2, done: 3, total: 0).fraction == 0)
        #expect(ModelInstallProgress.finished.fraction == 1)
        #expect(ModelInstallProgress.failed(.network).fraction == 0)
    }
}
