import Foundation
@testable import MeetingDomain
import Testing

@Suite struct MeetingRecordTests {
    let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .gmt

    @Test func 会議フォルダの名前は日時で重なれば番号を足す() {
        // 2026-11-12 04:05:06 UTC = 13:05:06 JST
        let date = Date(timeIntervalSince1970: 1_794_456_306)
        let base = MeetingFolderName.make(date: date, timeZone: tokyo)
        #expect(base == "2026-11-12_130506")
        #expect(MeetingFolderName.make(date: date, timeZone: tokyo, taken: [base]) == base + "-2")
        #expect(MeetingFolderName.make(date: date, timeZone: tokyo, taken: [base, base + "-2"]) == base + "-3")
    }

    @Test func 会議フォルダの名前として受け付けるもの() {
        #expect(MeetingFolderName.isValid("2026-11-12_130506"))
        #expect(MeetingFolderName.isValid("2026-11-12_130506-2"))
        #expect(MeetingFolderName.isValid("") == false)
        #expect(MeetingFolderName.isValid("..") == false)
        #expect(MeetingFolderName.isValid("../x") == false)
        #expect(MeetingFolderName.isValid(".hidden") == false)
        #expect(MeetingFolderName.isValid("abc") == false)
    }

    @Test func ディスクの空きは2GB未満なら始めない() {
        #expect(DiskSpaceRule.allowsStart(freeBytes: 2_000_000_000))
        #expect(DiskSpaceRule.allowsStart(freeBytes: 1_999_999_999) == false)
    }

    @Test func 場面ごとに録る経路と話者の呼び名() {
        #expect(AudioTrack.tracks(for: .web) == [.mic, .remote])
        #expect(AudioTrack.tracks(for: .roomToWeb) == [.mic, .remote])
        #expect(AudioTrack.tracks(for: .inPerson) == [.mic])
        #expect(AudioTrack.mic.channel(in: .web) == .me)
        #expect(AudioTrack.mic.channel(in: .roomToWeb) == .room)
        #expect(AudioTrack.mic.channel(in: .inPerson) == .inPerson)
        #expect(AudioTrack.remote.channel(in: .web) == .remote)
        #expect(AudioTrack.mic.file == .audioMic)
        #expect(AudioTrack.remote.file == .audioRemote)
    }

    @Test func 会議の記録は書いて読み戻せる() throws {
        let meta = MeetingMeta(
            id: "2026-11-12_130506",
            setup: MeetingSetup(scene: .roomToWeb, tags: ["acme", "定例"]),
            startedAt: Date(timeIntervalSince1970: 1_794_456_306),
            endedAt: Date(timeIntervalSince1970: 1_794_459_906),
            finalize: .failed(.transcription)
        )
        let decoded = try MeetingMeta.decode(try MeetingMeta.encode(meta))
        #expect(decoded == meta)
    }

    @Test func dashboardへ書き出していた頃のhandoffの欄が残る記録も読み次に書くときに落とす() throws {
        let meta = MeetingMeta(id: "2026-11-12_130506", setup: MeetingSetup(scene: .web, tags: ["acme"]), startedAt: Date(timeIntervalSince1970: 1_794_456_306), finalize: .done)
        var object = try #require(try JSONSerialization.jsonObject(with: MeetingMeta.encode(meta)) as? [String: Any])
        object["handoff"] = [
            "folder": "input/projects/acme/transcripts/2026-11-12_1305", "at": "2026-11-12T04:05:06Z", "provisional": false,
            "minutes": true, "minutesDigest": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        ]
        let decoded = try MeetingMeta.decode(try JSONSerialization.data(withJSONObject: object))
        #expect(decoded == meta)
        #expect(String(decoding: try MeetingMeta.encode(decoded), as: UTF8.self).contains("handoff") == false)
    }

    @Test func 二が済んでいない会議を見分ける() {
        let ended = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: .distantPast, endedAt: .distantPast, finalize: .pending)
        #expect(MeetingSummary(meta: ended, hasAudio: true).needsFinalize)
        #expect(MeetingSummary(meta: ended, hasAudio: false).needsFinalize == false)
        var done = ended
        done.finalize = .done
        #expect(MeetingSummary(meta: done, hasAudio: true).needsFinalize == false)
        var failed = ended
        failed.finalize = .failed(.diarization)
        #expect(MeetingSummary(meta: failed, hasAudio: true).needsFinalize)
        // 録音中に落ちた会議（終わりの時刻が無い）も数える。録音中の会議は呼ぶ側が id で除く
        var crashed = ended
        crashed.endedAt = nil
        #expect(MeetingSummary(meta: crashed, hasAudio: true).needsFinalize)
        // ② の途中で落ちた会議も
        var interrupted = ended
        interrupted.finalize = .running
        #expect(MeetingSummary(meta: interrupted, hasAudio: true).needsFinalize)
    }

    @Test func 二の前に音声が無くなった会議を見分ける() {
        let ended = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: .distantPast, endedAt: .distantPast, finalize: .pending)
        #expect(MeetingSummary(meta: ended, hasAudio: false).lostAudioBeforeFinalize)
        #expect(MeetingSummary(meta: ended, hasAudio: true).lostAudioBeforeFinalize == false)
        var running = ended
        running.finalize = .running
        #expect(MeetingSummary(meta: running, hasAudio: false).lostAudioBeforeFinalize)
        var done = ended
        done.finalize = .done
        #expect(MeetingSummary(meta: done, hasAudio: false).lostAudioBeforeFinalize == false)
        var failed = ended
        failed.finalize = .failed(.audioMissing)
        #expect(MeetingSummary(meta: failed, hasAudio: false).lostAudioBeforeFinalize == false)
    }

    @Test func 閉じずに終わった会議は音声の長さで終わりを補い二の途中なら待ちに戻す() {
        let start = Date(timeIntervalSince1970: 1_000)
        let crashed = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start, finalize: .pending)
        #expect(crashed.recovered(audioSeconds: 90)?.endedAt == start.addingTimeInterval(90))
        // 音声を読めなければ始まりと同じにする
        #expect(crashed.recovered(audioSeconds: nil)?.endedAt == start)
        #expect(crashed.recovered(audioSeconds: .nan)?.endedAt == start)
        #expect(crashed.recovered(audioSeconds: -5)?.endedAt == start)
        let interrupted = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start, endedAt: start, finalize: .running)
        #expect(interrupted.recovered(audioSeconds: 10) == MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start, endedAt: start, finalize: .pending))
        // 直すところが無ければ nil
        let fine = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start, endedAt: start, finalize: .failed(.write))
        #expect(fine.recovered(audioSeconds: 10) == nil)
    }

    @Test func 録った時刻が残っていれば音声の長さと遅い方を終わりにする() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let checked = MeetingMeta(id: "a", setup: MeetingSetup(scene: .web), startedAt: start, recordedUntil: start.addingTimeInterval(60))
        #expect(checked.recovered(audioSeconds: 75)?.endedAt == start.addingTimeInterval(75))
        #expect(checked.recovered(audioSeconds: 30)?.endedAt == start.addingTimeInterval(60))
        #expect(checked.recovered(audioSeconds: nil)?.endedAt == start.addingTimeInterval(60))
        let decoded = try MeetingMeta.decode(MeetingMeta.encode(checked))
        #expect(decoded.recordedUntil == start.addingTimeInterval(60))
    }

    @Test func 前の版の助言と下書きと固有名と議事録の型のキーは読まずに捨てる() throws {
        let old = #"{"id":"2026-11-12_130506","setup":{"scene":"web","advisorEnabled":true,"extraNouns":["Acme"],"liveDraft":true,"minutesType":"sales"},"startedAt":"2026-11-12T04:05:06Z","finalize":{"pending":{}},"minutes":{"done":{}}}"#
        let meta = try MeetingMeta.decode(Data(old.utf8))
        #expect(meta.setup == MeetingSetup(scene: .web))
        let again = try MeetingMeta.decode(try MeetingMeta.encode(meta))
        #expect(again == meta)
        let written = String(decoding: try MeetingMeta.encode(meta), as: UTF8.self)
        #expect(written.contains("advisorEnabled") == false && written.contains("minutesType") == false && written.contains("\"minutes\"") == false)
    }
}

@Suite struct RecordingWatchdogTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func 十分無音なら確認を出し五分答えが無ければ止める() {
        var w = RecordingWatchdog(startedAt: t0)
        do { let r = w.tick(now: t0.addingTimeInterval(599)); #expect(r == .keep) }
        do { let r = w.tick(now: t0.addingTimeInterval(600)); #expect(r == .ask(.silence)) }
        // 出したあとは答えを待つ
        do { let r = w.tick(now: t0.addingTimeInterval(899)); #expect(r == .keep) }
        do { let r = w.tick(now: t0.addingTimeInterval(900)); #expect(r == .stop(.silence)) }
    }

    @Test func 声が聞こえれば無音の数え直しと確認の取り下げ() {
        var w = RecordingWatchdog(startedAt: t0)
        w.heardVoice(at: t0.addingTimeInterval(500))
        do { let r = w.tick(now: t0.addingTimeInterval(1_000)); #expect(r == .keep) }
        do { let r = w.tick(now: t0.addingTimeInterval(1_100)); #expect(r == .ask(.silence)) }
        do { let withdrawn = w.heardVoice(at: t0.addingTimeInterval(1_150)); #expect(withdrawn, "取り下げを知らせる") }
        #expect(w.asking == nil)
        do { let withdrawn = w.heardVoice(at: t0.addingTimeInterval(1_160)); #expect(withdrawn == false) }
        do { let r = w.tick(now: t0.addingTimeInterval(1_500)); #expect(r == .keep) }
    }

    @Test func 三時間で確認し続けたらまた三時間後() {
        var w = RecordingWatchdog(startedAt: t0)
        let threeHours = RecordingWatchdog.maxDuration
        // 声は聞こえ続けている
        w.heardVoice(at: t0.addingTimeInterval(threeHours - 1))
        do { let r = w.tick(now: t0.addingTimeInterval(threeHours)); #expect(r == .ask(.longRecording)) }
        // 長さの確認は声が聞こえても下げない
        w.heardVoice(at: t0.addingTimeInterval(threeHours + 10))
        #expect(w.asking?.reason == .longRecording)
        w.continueRecording(now: t0.addingTimeInterval(threeHours + 20))
        #expect(w.asking == nil)
        w.heardVoice(at: t0.addingTimeInterval(2 * threeHours))
        do { let r = w.tick(now: t0.addingTimeInterval(2 * threeHours + 19)); #expect(r == .keep) }
        do { let r = w.tick(now: t0.addingTimeInterval(2 * threeHours + 20)); #expect(r == .ask(.longRecording)) }
    }

    @Test func 相手の音が三十秒届かなければ一度だけ知らせる() {
        var r = RemoteSilenceWatch(startedAt: t0)
        do { let r = r.tick(now: t0.addingTimeInterval(29)); #expect(r == nil) }
        do { let r = r.tick(now: t0.addingTimeInterval(30)); #expect(r == .permission) }
        do { let r = r.tick(now: t0.addingTimeInterval(60)); #expect(r == nil) }
        r.heardSound(at: t0.addingTimeInterval(61))
        do { let r = r.tick(now: t0.addingTimeInterval(91)); #expect(r == .permission) }
    }

    @Test func 出力の機器が変わったあとの無音は原因を変えて知らせ音が届けば戻す() {
        var r = RemoteSilenceWatch(startedAt: t0)
        r.heardSound(at: t0.addingTimeInterval(10))
        r.deviceChanged()
        do { let r = r.tick(now: t0.addingTimeInterval(40)); #expect(r == .deviceChanged) }
        r.heardSound(at: t0.addingTimeInterval(41))
        #expect(r.deviceChangedSinceSound == false)
        do { let r = r.tick(now: t0.addingTimeInterval(71)); #expect(r == .permission) }
    }
}

@Suite struct TrackTimelineTests {
    @Test func 先に飛んだぶんを無音で埋める() {
        var t = TrackTimeline(sampleRate: 16_000)
        do { let r = t.place(startSeconds: 0, frames: 1_600); #expect(r == 0) }
        #expect(t.framesWritten == 1_600)
        // 0.1 秒の続き（ちょうど）
        do { let r = t.place(startSeconds: 0.1, frames: 1_600); #expect(r == 0) }
        // 0.5 秒欠けた
        do { let r = t.place(startSeconds: 0.7, frames: 1_600); #expect(r == 8_000) }
        #expect(t.framesWritten == 1_600 * 3 + 8_000)
        #expect(abs(t.secondsWritten - 0.8) < 1e-9)
    }

    @Test func 端数のずれと手前に戻ったバッファは埋めない() {
        var t = TrackTimeline(sampleRate: 16_000)
        _ = t.place(startSeconds: 0, frames: 1_600)
        // 20 ms 以内のずれ
        do { let r = t.place(startSeconds: 0.115, frames: 1_600); #expect(r == 0) }
        // 手前に戻った（捨てずに続けて書く）
        do { let r = t.place(startSeconds: 0.05, frames: 1_600); #expect(r == 0) }
        #expect(t.framesWritten == 4_800)
    }

    @Test func 少しの先行は頭を削って合わせ直し大きな戻りは削らず数える() {
        var t = TrackTimeline(sampleRate: 16_000)
        _ = t.place(startSeconds: 0, frames: 16_000)
        // 機器の時計が速く、30 ms 先に書いている
        let p = t.plan(startSeconds: 0.97, frames: 1_600)
        #expect(p == TrackTimeline.Placement(skip: 480))
        #expect(t.place(startSeconds: 0.97, frames: 1_600) == 0)
        #expect(t.framesWritten == 16_000 + 1_120)
        #expect(t.trimmedFrames == 480)
        // 先行がバッファより長くても、バッファの長さまでしか削らない
        var short = TrackTimeline(sampleRate: 16_000)
        _ = short.place(startSeconds: 0, frames: 16_000)
        #expect(short.plan(startSeconds: 0.96, frames: 100) == TrackTimeline.Placement(skip: 100))
        // 0.5 秒の戻り（時計の飛び）は削らない
        #expect(t.plan(startSeconds: 0.57, frames: 1_600) == TrackTimeline.Placement(jumpedBack: true))
        _ = t.place(startSeconds: 0.57, frames: 1_600)
        #expect(t.backwardJumps == 1)
        #expect(t.framesWritten == 16_000 + 1_120 + 1_600)
    }

    @Test func 書けなかったぶんは進めず次の前の無音で埋まる() {
        let t = TrackTimeline(sampleRate: 16_000)
        // 0〜0.1 秒を書けなかった（進めない）
        _ = t.plan(startSeconds: 0, frames: 1_600)
        #expect(t.framesWritten == 0)
        // 次は 0.1 秒から。書けなかったぶんを無音で埋める
        #expect(t.plan(startSeconds: 0.1, frames: 1_600).silence == 1_600)
    }

    @Test func 会議の途中から始まった経路は頭を無音で埋める() {
        var t = TrackTimeline(sampleRate: 16_000)
        do { let r = t.place(startSeconds: 2, frames: 160); #expect(r == 32_000) }
    }
}
