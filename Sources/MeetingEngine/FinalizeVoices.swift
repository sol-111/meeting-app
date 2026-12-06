import AppLogging
import Foundation
import MeetingDomain
import TranscriptDomain
import TranscriptEngine

/// ② の中で自分の声を覚える・見分ける（docs/decisions/2026-12-04_meeting-voiceprints.md「実装（自分だけ）」）。
/// 失敗しても ② は失敗にしない（止めたときだけ投げ直す）
enum FinalizeVoices {
    private static let log = AppLog.logger("voice")

    /// マイクの区間ごとの特徴（Web 会議の自分の声。回り込みを除いたあとで選び直す）
    struct MicSample: Sendable {
        var span: TimeSpan
        var vector: [Float]
    }

    /// 1 本の経路の、話者分離の話者 → 重心
    struct RoomTrack: Sendable {
        var track: FinalTranscript.Track
        var centroids: [String: VoiceCentroid]
    }

    static func micSamples(_ samples: [Float], texts: [RecognizedText], steps: any FinalizeSteps) async throws(FinalizeFailure) -> [MicSample] {
        let spans = VoiceSpans.pick(texts.map { TimeSpan(start: $0.start, end: $0.end) })
        guard spans.reduce(0, { $0 + $1.duration }) >= VoiceTuning.minTotalSeconds else { return [] }
        do {
            let vectors = try await steps.voiceEmbeddings(samples, spans: spans)
            guard vectors.count == spans.count else { return [] }
            return zip(spans, vectors).map { MicSample(span: $0, vector: $1) }
        } catch {
            if error == .cancelled || Task.isCancelled { throw .cancelled }
            log.error("マイクの声の特徴を取れません: \(error.rawValue, privacy: .public)")
            return []
        }
    }

    static func roomCentroids(_ samples: [Float], segments: [SpeakerSegment], steps: any FinalizeSteps) async throws(FinalizeFailure) -> [String: VoiceCentroid] {
        var result: [String: VoiceCentroid] = [:]
        for (speaker, spans) in VoiceSpans.bySpeaker(segments).sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { throw .cancelled }
            do {
                if let centroid = try await VoiceExtraction.centroid(samples, spans: spans, steps: steps) { result[speaker] = centroid }
            } catch {
                if error == .cancelled || Task.isCancelled { throw .cancelled }
                log.error("話者の声の特徴を取れません: \(error.rawValue, privacy: .public)")
            }
        }
        return result
    }

    /// 回り込み（相手の声がマイクに入った分）を除いて残った自分の発言に重なる区間だけで重心を作る
    static func micCentroid(_ samples: [MicSample], utterances: [Utterance]) -> VoiceCentroid? {
        let mine = utterances.filter { $0.channel == .me }
        let remote = utterances.filter { $0.channel == .remote }
        func overlap(_ span: TimeSpan, _ u: Utterance) -> Double { max(0, min(span.end, u.end) - max(span.start, u.start)) }
        let kept = samples.filter { sample in
            let covered = mine.reduce(0) { $0 + overlap(sample.span, $1) }
            return covered >= sample.span.duration * 0.5 && !remote.contains { overlap(sample.span, $0) > 0 }
        }
        return VoiceCentroid.make(kept.map { ($0.vector, $0.span.duration) })
    }

    /// 話者ごとの重心を書き、覚えた声に近い話者に「自分」を付ける。変えた会議の記録を返す
    static func apply(
        id: String, meta: MeetingMeta, room: RoomTrack?, mic: [MicSample], utterances: [Utterance], store: MeetingStore, now: Date
    ) -> MeetingMeta {
        var profile = store.voiceProfile()
        guard profile.enabled else { return meta }
        if let centroid = micCentroid(mic, utterances: utterances) {
            do {
                profile = try store.updateVoiceProfile { $0.learn(centroid, at: now) }
                log.notice("Web 会議のマイクから自分の声を覚えました: \(Int(centroid.seconds), privacy: .public) 秒・\(profile.voice?.meetings ?? 0, privacy: .public) 回目")
            } catch {
                log.error("覚えた声を書けません")
            }
        }
        guard let room else { return meta }
        let numbers = FinalTranscript.speakerNumbers(room.track)
        var speakers: [Int: VoiceCentroid] = [:]
        for (key, centroid) in room.centroids {
            if let number = numbers[key] { speakers[number] = centroid }
        }
        let previous = store.meetingVoices(id)
        var next = meta
        if let old = next.automaticSelf { next.speakerNames.set(old, "") }
        next.voiceSelf = nil
        let decision: VoiceDecision
        var scores: [Int: Double] = [:]
        if previous?.rejected == true {
            decision = VoiceDecision(chosen: nil, reason: .rejected)
        } else if next.speakerNames.names.contains(where: { VoiceSelfNaming.isTarget($0.key.channel) && VoiceSelfNaming.isSelf($0.value) }) {
            decision = VoiceDecision(chosen: nil, reason: .alreadyNamed)
        } else if let voice = profile.voice {
            let result = VoiceMatch.decide(voice: voice.vector, speakers: speakers)
            decision = result.decision
            scores = result.scores
        } else {
            decision = VoiceDecision(chosen: nil, reason: speakers.isEmpty ? .noCandidates : .noVoice)
        }
        let ranked = scores.values.sorted(by: >).map { String(format: "%.3f", $0) }.joined(separator: ",")
        log.notice(
            "自分の声の判定: \(decision.reason.rawValue, privacy: .public)・話者 \(speakers.count, privacy: .public)・近さ [\(ranked, privacy: .public)]・下限 \(decision.threshold, privacy: .public)・余白 \(decision.margin, privacy: .public)"
        )
        let channel = room.track.channel
        let voices = MeetingVoices(
            speakers: speakers.sorted { $0.key < $1.key }.map { MeetingVoices.Speaker(channel: channel, number: $0.key, centroid: $0.value, score: scores[$0.key]) },
            decision: decision,
            rejected: previous?.rejected ?? false
        )
        do {
            try store.writeMeetingVoices(id, voices)
        } catch {
            log.error("話者の声の特徴を書けません")
        }
        if let number = decision.chosen {
            let label = SpeakerLabel(channel: channel, number: number)
            if next.speakerNames.names[label] == nil {
                next.speakerNames.set(label, VoiceSelfNaming.name)
                next.voiceSelf = label
            }
        }
        guard next != meta else { return meta }
        do {
            let names = next.speakerNames, voiceSelf = next.voiceSelf
            return try store.update(id) {
                $0.speakerNames = names
                $0.voiceSelf = voiceSelf
            }
        } catch {
            log.error("自分の名前を書けません")
            return meta
        }
    }
}
