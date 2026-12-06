import Foundation
import TranscriptDomain

/// 録音中に Feature へ流すもの。音のバッファは流さない（docs/decisions/2026-11-11_meeting-advisor.md「モジュール構成（追加分）」）
public enum MeetingEvent: Equatable, Sendable {
    /// 録音を始めた
    case started(MeetingMeta)
    /// 確定した発言（① の認識。マイク側は回り込みの重複除去を通したもの）
    case utterance(Utterance)
    case translation(TranslatedLine)
    /// 確定前の文（経路ごとに最新だけ）
    case partial(Channel, String)
    /// 1 秒ごとの大きさ（dBFS）
    case level(AudioTrack, Float)
    /// 自分の声を録っているマイク（開いた・作り直した・ヘッドセットの形が変わったとき）
    case microphone(MicrophoneStatus)
    case microphoneSilent
    case microphoneResumed
    /// 認識が追いつかず捨てた音のかたまりの数（累計）
    case recognitionLagging(dropped: Int)
    /// 相手の音が 30 秒届いていない。原因の見込みで案内を変える
    case remoteSilent(RemoteSilenceCause)
    /// 録れているかの印が変わった（緑・黄・赤と理由）
    case health(RecordingHealth)
    /// 無音の「録音を続けますか」を、声が戻ったので取り下げた
    case askWithdrawn
    /// 「録音を続けますか」
    case askContinue(RecordingWatchdog.Reason)
    /// 録音中の問題（録音は続く）
    case problem(MeetingProblem)
    /// 録音を止めた（ファイルは閉じた）
    case stopped(StopReason)
}

/// 録音を止めた理由
public enum StopReason: String, Codable, Equatable, Sendable, CaseIterable {
    case user
    /// 確認に答えが無かった
    case noAnswer
    /// スリープ・蓋閉じ
    case sleep
    /// アプリの終了
    case appQuit
    /// 録音を続けられない失敗
    case failure
}

/// 録音中の問題（文面は画面の側が持つ）
public enum MeetingProblem: Equatable, Sendable {
    /// 録音ファイルに書けなかった（回数）
    case writeFailed(AudioTrack, count: Int)
    /// その経路の認識が止まった
    case recognitionFailed(AudioTrack)
    /// 相手の音を取れない（tap を作れない）。マイクだけで続ける
    case remoteUnavailable
    /// 機器が変わってマイクを作り直した
    case inputRebuilt
    /// 機器が変わったあとマイクを開き直せず、試し直している（その間の音は欠ける）
    case inputLost
    /// 出力の機器・tap の形式が変わって相手の音の経路を作り直した
    case remoteRebuilt
    /// 相手の音の経路を作り直せず、試し直している（その間の音は欠ける）
    case remoteLost
    /// 書き起こしのファイルに書けなかった
    case transcriptWriteFailed
    case translationFailed
    /// 録音中にディスクの空きが少なくなった（録音は続く）
    case diskSpaceLow(DiskSpaceLevel)
}

/// 相手の音が届かない原因の見込み
public enum RemoteSilenceCause: String, Equatable, Sendable, CaseIterable {
    /// 許可が無い見込み（tap の許可が無いと、エラーではなく無音が流れる）
    case permission
    /// 出力の機器が変わったあと（会議アプリが別の機器へ出している・作り直しが効いていない見込み）
    case deviceChanged
}

/// 録音を始められない理由
public enum StartFailure: Error, Equatable, Sendable {
    /// すでに録音している
    case alreadyRecording
    /// ディスクの空きが足りない（空きのバイト数）
    case diskSpace(Int64)
    /// マイクを使う許可が無い
    case microphoneDenied
    /// マイクを開けない
    case microphoneUnavailable
    /// 既定の入力が Bluetooth で内蔵マイクが無いので開かなかった（「既定の入力」を選べば開く）
    case microphoneBluetoothOnly
    /// 会議フォルダ・ファイルを作れない
    case storage
}

/// ② の進み具合
public struct FinalizeProgress: Equatable, Sendable {
    public enum Step: String, Equatable, Sendable, CaseIterable {
        case waiting
        case loadingModels
        case detectingSpeech
        case transcribing
        case diarizing
        case writing
    }

    public var meetingID: String
    public var step: Step
    /// 0〜1（段の中の進み。分からなければ 0）
    public var fraction: Double
    /// 済んだ・失敗した
    public var state: FinalizeState

    public init(meetingID: String, step: Step, fraction: Double = 0, state: FinalizeState) {
        self.meetingID = meetingID
        self.step = step
        self.fraction = fraction
        self.state = state
    }
}
