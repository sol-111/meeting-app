import Foundation

/// 止め忘れの見張り（docs/decisions/2026-11-11_meeting-advisor.md「録音の始まりと終わり」）。時刻は呼ぶ側が渡す（テストで差し替える）。
/// - 両方の経路が 10 分無音なら「録音を続けますか」を出し、5 分答えが無ければ止める
/// - 3 時間たったら同じ確認を出す（続けたら、そこからまた 3 時間）
public struct RecordingWatchdog: Equatable, Sendable {
    /// 案: 無音とみなして確認を出すまで
    public static let silenceLimit: TimeInterval = 600
    /// 案: 確認に答えが無いまま止めるまで
    public static let answerLimit: TimeInterval = 300
    /// 案: 長さで確認を出す間隔
    public static let maxDuration: TimeInterval = 3 * 3600

    public enum Reason: String, Codable, Equatable, Sendable, CaseIterable {
        case silence
        case longRecording
    }

    public enum Decision: Equatable, Sendable {
        case keep
        /// 確認を出す（出した時だけ返す）
        case ask(Reason)
        /// 答えが無いので止める
        case stop(Reason)
    }

    public private(set) var lastVoiceAt: Date
    public private(set) var nextLongCheck: Date
    public private(set) var asking: (reason: Reason, since: Date)?

    public init(startedAt: Date) {
        lastVoiceAt = startedAt
        nextLongCheck = startedAt.addingTimeInterval(Self.maxDuration)
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.lastVoiceAt == b.lastVoiceAt && a.nextLongCheck == b.nextLongCheck
            && a.asking?.reason == b.asking?.reason && a.asking?.since == b.asking?.since
    }

    /// どちらかの経路で声（無音のしきい値を超えた音）が聞こえた。無音の確認を取り下げたら true（画面に知らせる）
    @discardableResult
    public mutating func heardVoice(at time: Date) -> Bool {
        lastVoiceAt = max(lastVoiceAt, time)
        // 無音の確認を出している間に声が戻ったら、確認を下げる
        guard asking?.reason == .silence else { return false }
        asking = nil
        return true
    }

    /// 1 秒ごとくらいに呼ぶ
    public mutating func tick(now: Date) -> Decision {
        if let asking {
            return now.timeIntervalSince(asking.since) >= Self.answerLimit ? .stop(asking.reason) : .keep
        }
        if now >= nextLongCheck {
            asking = (.longRecording, now)
            return .ask(.longRecording)
        }
        if now.timeIntervalSince(lastVoiceAt) >= Self.silenceLimit {
            asking = (.silence, now)
            return .ask(.silence)
        }
        return .keep
    }

    /// 人が「続ける」を押した
    public mutating func continueRecording(now: Date) {
        if asking?.reason == .longRecording { nextLongCheck = now.addingTimeInterval(Self.maxDuration) }
        lastVoiceAt = max(lastVoiceAt, now)
        asking = nil
    }
}

/// 相手の音が届いていないことの見張り（tap の許可が無いと無音が流れる。出力の機器が変わったあとも止まりうる）
public struct RemoteSilenceWatch: Equatable, Sendable {
    /// 案: 相手側が無音のまま、この秒数たったら知らせる
    public static let limit: TimeInterval = 30

    public private(set) var lastSoundAt: Date
    public private(set) var reported = false
    /// 最後に音が届いてから、出力の機器が変わったか
    public private(set) var deviceChangedSinceSound = false

    public init(startedAt: Date) {
        lastSoundAt = startedAt
    }

    public mutating func heardSound(at time: Date) {
        lastSoundAt = max(lastSoundAt, time)
        reported = false
        deviceChangedSinceSound = false
    }

    /// 出力の機器が変わった（作り直した・作り直せない）。届かない原因の見込みを変える
    public mutating func deviceChanged() {
        deviceChangedSinceSound = true
    }

    /// 知らせるときだけ原因の見込みを返す（続けて無音でも 1 度だけ）
    public mutating func tick(now: Date) -> RemoteSilenceCause? {
        guard !reported, now.timeIntervalSince(lastSoundAt) >= Self.limit else { return nil }
        reported = true
        return deviceChangedSinceSound ? .deviceChanged : .permission
    }
}

/// 経路ごとの時刻の合わせ（docs/decisions/2026-11-11_meeting-advisor.md「時刻と欠け」）。
/// 書いたフレーム数を持ち、次のバッファの開始時刻が先に飛んでいたら、その差を無音で埋める。
/// 機器の時計が host time より速いと、書いた位置が少しずつ先へ行く。先行が `resyncLimitSeconds` 以下なら、バッファの頭を削って合わせ直す。
/// それを超えて手前に戻ったバッファ（時計の飛び）は、捨てずにいまの位置に続けて書き、回数だけ数える（捨てると発言が欠ける）
public struct TrackTimeline: Equatable, Sendable {
    /// これ以下のずれは埋めも削りもしない（時計の丸めと変換の端数）
    public static let gapToleranceSeconds = 0.02
    /// 案: 先行がこれ以下なら頭を削って合わせ直す（ゆっくりしたずれ）。これを超える戻りは時計の飛びとみなし、削らない
    public static let resyncLimitSeconds = 0.05

    /// 1 つのバッファの置き方
    public struct Placement: Equatable, Sendable {
        /// 前に書く無音のフレーム数
        public var silence: Int
        /// バッファの頭から削るフレーム数（先行の合わせ直し）
        public var skip: Int
        /// 時計の飛びで手前に戻った（削らずに続けて書く）
        public var jumpedBack: Bool

        public init(silence: Int = 0, skip: Int = 0, jumpedBack: Bool = false) {
            self.silence = silence
            self.skip = skip
            self.jumpedBack = jumpedBack
        }
    }

    public let sampleRate: Double
    public private(set) var framesWritten: Int64 = 0
    /// 合わせ直しで削ったフレーム数の累計（ログに出す）
    public private(set) var trimmedFrames: Int64 = 0
    /// 時計の飛びで手前に戻った回数（ログに出す）
    public private(set) var backwardJumps = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    /// 書いた長さ（秒）
    public var secondsWritten: Double { Double(framesWritten) / sampleRate }

    /// バッファの置き方を決める（まだ進めない。書けたぶんだけ `advance` で進める）
    public func plan(startSeconds: Double, frames: Int) -> Placement {
        let expected = Int64((startSeconds * sampleRate).rounded())
        let gap = expected - framesWritten
        let tolerance = Int64(Self.gapToleranceSeconds * sampleRate)
        if gap > tolerance { return Placement(silence: Int(gap)) }
        guard gap < -tolerance else { return Placement() }
        let ahead = -gap
        if ahead <= Int64(Self.resyncLimitSeconds * sampleRate) {
            return Placement(skip: Int(min(ahead, Int64(max(0, frames)))))
        }
        return Placement(jumpedBack: true)
    }

    /// 書けたぶんだけ進める（書き込みに失敗したぶんは進めない。次のバッファの前の無音で埋まる）
    public mutating func advance(silence: Int = 0, frames: Int = 0) {
        framesWritten += Int64(max(0, silence)) + Int64(max(0, frames))
    }

    /// 合わせ直し・時計の飛びを数える（置き方を決めたら 1 回呼ぶ）
    public mutating func record(_ placement: Placement) {
        trimmedFrames += Int64(placement.skip)
        if placement.jumpedBack { backwardJumps += 1 }
    }

    /// 置いて進める（全部書けた前提）。返り値はその前に書く無音のフレーム数
    public mutating func place(startSeconds: Double, frames: Int) -> Int {
        let placement = plan(startSeconds: startSeconds, frames: frames)
        record(placement)
        advance(silence: placement.silence, frames: frames - placement.skip)
        return placement.silence
    }
}
