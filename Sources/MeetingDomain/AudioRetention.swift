import Foundation

/// ② が済まなかった会議の音声を残す期間（docs/decisions/2026-11-11_meeting-advisor.md「保存」）。
/// 音声は ② が済めば消える。失敗・取り消しで残った音声は、終わってから 7 日（案）で消す。消す前に案内し、案内してから 1 日（案）は消さない
public enum AudioRetention {
    /// 案: 残す日数
    public static let keepSeconds: TimeInterval = 7 * 24 * 3600
    /// 案: 案内してから消すまでの最短の間（案内を見ずに消えないように）
    public static let noticeLeadSeconds: TimeInterval = 24 * 3600

    public struct Plan: Equatable, Sendable {
        /// 案内する会議と、音声を消す日時（会議の id → 日時）
        public var expiring: [String: Date] = [:]
        /// いま初めて案内する会議（記録に案内の時刻を書く）
        public var newlyNoticed: [String] = []
        /// 音声を消す会議
        public var delete: [String] = []

        public init(expiring: [String: Date] = [:], newlyNoticed: [String] = [], delete: [String] = []) {
            self.expiring = expiring
            self.newlyNoticed = newlyNoticed
            self.delete = delete
        }
    }

    /// 期限の近い・過ぎた音声を決める。録音中・② の待ちか途中の会議は `excluding` で除く。
    /// 対象は音声が残っていて ② が済んでいない（待ち・失敗）会議。基準は終わりの時刻（無ければ始まり）
    public static func plan(_ meetings: [MeetingSummary], now: Date, excluding: Set<String> = []) -> Plan {
        var plan = Plan()
        for summary in meetings where summary.hasAudio && !excluding.contains(summary.id) {
            switch summary.meta.finalize {
            case .done, .running: continue
            case .pending, .failed: break
            }
            let expiry = (summary.meta.endedAt ?? summary.meta.startedAt).addingTimeInterval(keepSeconds)
            if let noticed = summary.meta.audioNoticeAt {
                let deleteAt = max(expiry, noticed.addingTimeInterval(noticeLeadSeconds))
                if now >= deleteAt {
                    plan.delete.append(summary.id)
                } else {
                    plan.expiring[summary.id] = deleteAt
                }
            } else if now >= expiry.addingTimeInterval(-noticeLeadSeconds) {
                plan.newlyNoticed.append(summary.id)
                plan.expiring[summary.id] = max(expiry, now.addingTimeInterval(noticeLeadSeconds))
            }
        }
        return plan
    }
}

/// 起動時に音声の期限を当てた結果（画面の案内に使う）
public struct AudioRetentionReport: Equatable, Sendable {
    /// 案内する会議と、音声を消す日時
    public var expiring: [String: Date]
    /// 音声を消した会議
    public var deleted: [String]

    public init(expiring: [String: Date] = [:], deleted: [String] = []) {
        self.expiring = expiring
        self.deleted = deleted
    }
}

/// ② に使うモデルを置く進み具合（アプリから置く。docs/decisions/2026-11-11_meeting-advisor.md「依存の追加で守ること」）
public enum ModelInstallProgress: Equatable, Sendable {
    /// `model` 番目（1 から）/ `models` 個のモデルの、`done` / `total` ファイル目
    case downloading(model: Int, models: Int, done: Int, total: Int)
    case finished
    case failed(ModelInstallFailure)

    /// 全体の進み（0〜1）
    public var fraction: Double {
        switch self {
        case let .downloading(model, models, done, total):
            guard models > 0 else { return 0 }
            let within = total > 0 ? Double(done) / Double(total) : 0
            return min(1, max(0, (Double(model - 1) + within) / Double(models)))
        case .finished: return 1
        case .failed: return 0
        }
    }
}

/// モデルを置けなかった理由（文面は画面の側が持つ）
public enum ModelInstallFailure: String, Error, Equatable, Sendable, CaseIterable {
    /// 落としたファイルの SHA-256 が固定と違う（置かずに捨てた）
    case hashMismatch
    /// 許していない宛先へ転送されそうになった
    case disallowedHost
    /// 通信に失敗した（HTTP の失敗を含む）
    case network
    /// 別の置き作業が走っている
    case busy
    /// 書けない・そのほか
    case other
}
