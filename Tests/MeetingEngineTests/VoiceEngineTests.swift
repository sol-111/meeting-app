@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain
import TranscriptEngine

/// 声の特徴を返す偽の段。区間の真ん中の時刻で、どの声かを決める
final class VoiceFakeSteps: FinalizeSteps {
    /// 1 本の経路の長さ（秒）
    let seconds: Double
    /// 経路を読む順に返す文
    private let script: Mutex<[[RecognizedText]]>
    let segments: [SpeakerSegment]
    /// 時刻 → 声の並び
    let voice: @Sendable (Double) -> [Float]
    private let embedded = Mutex(0)

    init(seconds: Double = 60, script: [[RecognizedText]], segments: [SpeakerSegment] = [], voice: @escaping @Sendable (Double) -> [Float]) {
        self.seconds = seconds
        self.script = Mutex(script)
        self.segments = segments
        self.voice = voice
    }

    var embedCount: Int { embedded.withLock { $0 } }

    func prepare() async throws(FinalizeFailure) {}

    func readAudio(_ url: URL) async throws(FinalizeFailure) -> [Float] {
        [Float](repeating: 0.1, count: Int(seconds * 16_000))
    }

    func speechSpans(_ samples: [Float]) async throws(FinalizeFailure) -> [TimeSpan] {
        [TimeSpan(start: 0, end: Double(samples.count) / 16_000)]
    }

    func transcribe(_ samples: [Float], chunks: [TimeSpan], language: MeetingLanguage) async throws(FinalizeFailure) -> [RecognizedText] {
        script.withLock { $0.isEmpty ? [] : $0.removeFirst() }
    }

    func diarize(_ samples: [Float]) async throws(FinalizeFailure) -> [SpeakerSegment] { segments }

    func voiceEmbeddings(_ samples: [Float], spans: [TimeSpan]) async throws(FinalizeFailure) -> [[Float]] {
        embedded.withLock { $0 += spans.count }
        return spans.map { voice(($0.start + $0.end) / 2) }
    }
}

@Suite struct VoiceEngineTests {
    let temp: TempRoot
    let store: MeetingStore
    static let date = Date(timeIntervalSince1970: 1_800_000_000)
    static let me: [Float] = [1, 0, 0]
    static let sato: [Float] = [0, 1, 0]
    static let suzuki: [Float] = [0, 0, 1]

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    func recorded(_ scene: MeetingScene) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: scene), at: Self.date)
        meta.endedAt = Self.date
        try store.save(meta)
        for track in AudioTrack.tracks(for: scene) {
            let recorder = try ChannelRecorder(track: track, fileURL: store.url(meta.id, track.file))
            recorder.append(try #require(toneBuffer(seconds: 1, amplitude: 0)), startSeconds: 0)
            recorder.close()
        }
        return meta
    }

    /// 0〜20 秒 佐藤、20〜40 秒 自分、40〜60 秒 鈴木の対面の会議
    func inPersonSteps() -> VoiceFakeSteps {
        let texts = [
            RecognizedText(start: 1, end: 19, text: "佐藤の話"), RecognizedText(start: 21, end: 39, text: "自分の話"),
            RecognizedText(start: 41, end: 59, text: "鈴木の話"),
        ]
        let segments = [
            SpeakerSegment(speaker: "S1", start: 0, end: 20), SpeakerSegment(speaker: "S2", start: 20, end: 40),
            SpeakerSegment(speaker: "S3", start: 40, end: 60),
        ]
        return VoiceFakeSteps(script: [texts], segments: segments) { t in t < 20 ? Self.sato : t < 40 ? Self.me : Self.suzuki }
    }

    func run(_ id: String, _ steps: any FinalizeSteps) async {
        let queue = FinalizeQueue(store: store, steps: steps, now: { Self.date })
        await queue.enqueue(id)
        await queue.waitUntilIdle()
    }

    @Test func 対面で覚えた声に近い話者に自分と付ける() async throws {
        try store.saveVoiceProfile(VoiceProfile(voice: SelfVoice(vector: Self.me, meetings: 2, seconds: 60, updatedAt: Self.date)))
        let meta = try recorded(.inPerson)
        await run(meta.id, inPersonSteps())
        let after = try store.meta(meta.id)
        #expect(after.finalize == .done)
        let label = SpeakerLabel(channel: .inPerson, number: 2)
        #expect(after.speakerNames.names == [label: "自分"])
        #expect(after.automaticSelf == label)
        let voices = try #require(store.meetingVoices(meta.id))
        #expect(voices.speakers.map(\.number) == [1, 2, 3])
        #expect(voices.decision?.chosen == 2)
        #expect(voices.decision?.reason == .matched)
        #expect(voices.speakers.first { $0.number == 2 }?.score.map { abs($0 - 1) < 1e-6 } == true)
        let text = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(text.contains("自分: 自分の話"))
        // 音声は今までどおり消す
        #expect(store.hasAudio(meta.id) == false)
    }

    @Test func 声を覚えていなければ付けずに特徴だけ残す() async throws {
        let meta = try recorded(.inPerson)
        await run(meta.id, inPersonSteps())
        let after = try store.meta(meta.id)
        #expect(after.speakerNames.isEmpty)
        #expect(after.voiceSelf == nil)
        let voices = try #require(store.meetingVoices(meta.id))
        #expect(voices.decision?.reason == .noVoice)
        #expect(voices.speakers.count == 3)
    }

    @Test func 自分ではないとされた会議は作り直しても付けない() async throws {
        try store.saveVoiceProfile(VoiceProfile(voice: SelfVoice(vector: Self.me, meetings: 1, seconds: 20, updatedAt: Self.date)))
        let meta = try recorded(.inPerson)
        try store.writeMeetingVoices(meta.id, MeetingVoices(rejected: true))
        await run(meta.id, inPersonSteps())
        #expect(try store.meta(meta.id).speakerNames.isEmpty)
        let voices = try #require(store.meetingVoices(meta.id))
        #expect(voices.rejected)
        #expect(voices.decision?.reason == .rejected)
    }

    @Test func 見分けないにしていれば特徴を取らない() async throws {
        try store.saveVoiceProfile(VoiceProfile(enabled: false, voice: SelfVoice(vector: Self.me, meetings: 1, seconds: 20, updatedAt: Self.date)))
        let meta = try recorded(.inPerson)
        let steps = inPersonSteps()
        await run(meta.id, steps)
        #expect(steps.embedCount == 0)
        #expect(store.meetingVoices(meta.id) == nil)
        #expect(try store.meta(meta.id).speakerNames.isEmpty)
    }

    @Test func Web会議のマイクから自分の声を覚え回り込みの区間は使わない() async throws {
        let meta = try recorded(.web)
        // マイク: 0〜18 秒 自分、30〜45 秒 相手の声の回り込み（相手の経路と重なる）
        let mic = [
            RecognizedText(start: 0, end: 9, text: "自分の話"), RecognizedText(start: 10, end: 18, text: "続きの話"),
            RecognizedText(start: 30, end: 45, text: "相手の話"),
        ]
        let remote = [RecognizedText(start: 30, end: 45, text: "相手の話")]
        let steps = VoiceFakeSteps(script: [mic, remote], segments: [SpeakerSegment(speaker: "S1", start: 30, end: 45)]) { t in
            t < 20 ? Self.me : Self.sato
        }
        await run(meta.id, steps)
        let voice = try #require(store.voiceProfile().voice)
        #expect(voice.meetings == 1)
        // 0〜8・8〜9（捨てる）・10〜18 秒の 16 秒
        #expect(voice.seconds == 16)
        #expect(voice.vector == Self.me)
        #expect(voice.updatedAt == Self.date)
        // Web 会議の相手は声で見分けない
        #expect(store.meetingVoices(meta.id) == nil)
    }

    @Test func マイクの声が短ければ覚えない() async throws {
        let meta = try recorded(.web)
        let steps = VoiceFakeSteps(script: [[RecognizedText(start: 0, end: 5, text: "短い")], []]) { _ in Self.me }
        await run(meta.id, steps)
        #expect(store.voiceProfile().voice == nil)
        #expect(try store.meta(meta.id).finalize == .done)
    }

    @Test func 覚える声の置き場は読んで変えて書く() throws {
        try store.updateVoiceProfile { $0.enabled = false }
        try store.updateVoiceProfile { $0.learn(VoiceCentroid(vector: Self.me, seconds: 12), at: Self.date) }
        #expect(store.voiceProfile() == VoiceProfile(enabled: false, voice: SelfVoice(vector: Self.me, meetings: 1, seconds: 12, updatedAt: Self.date)))
        try Data("壊れた".utf8).write(to: store.voiceProfileURL)
        #expect(store.voiceProfile() == VoiceProfile())
    }

    @Test func 声を覚える録音は確定版を作っている間は断る() async throws {
        let queue = FinalizeQueue(store: store, steps: inPersonSteps())
        let quiet = await queue.enrollmentCentroid([Float](repeating: 0, count: 16_000 * 20))
        #expect(quiet == .failure(.tooQuiet))
        let voiced = await queue.enrollmentCentroid([Float](repeating: 0.1, count: 16_000 * 20))
        // 偽の段は 20〜40 秒が自分なので、0〜20 秒は佐藤の声になる
        #expect(voiced == .success(VoiceCentroid(vector: Self.sato, seconds: 20)))
    }
}

extension MeetingCoordinatorTests {
    @Test func 自動の自分を外すと印を残し人が付けた自分の声を覚える() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let p1 = SpeakerLabel(channel: .inPerson, number: 1), p2 = SpeakerLabel(channel: .inPerson, number: 2)
        var meta = try store.create(setup: MeetingSetup(scene: .inPerson), at: Date())
        meta.finalize = .done
        meta.speakerNames = SpeakerNames([p1: "自分"])
        meta.voiceSelf = p1
        try store.save(meta)
        let lines = [Utterance(speaker: p1, start: 0, end: 1, text: "はい"), Utterance(speaker: p2, start: 1, end: 2, text: "どうも")]
        try store.write(Data(try lines.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        try store.writeMeetingVoices(meta.id, MeetingVoices(speakers: [
            .init(channel: .inPerson, number: 1, centroid: VoiceCentroid(vector: [0, 1], seconds: 20)),
            .init(channel: .inPerson, number: 2, centroid: VoiceCentroid(vector: [1, 0], seconds: 30)),
        ]))
        try await c.setSpeakerNames(meta.id, SpeakerNames([p2: "自分"]))
        let after = try store.meta(meta.id)
        #expect(after.voiceSelf == nil)
        #expect(after.speakerNames.names == [p2: "自分"])
        #expect(store.meetingVoices(meta.id)?.rejected == true)
        let voice = try #require(store.voiceProfile().voice)
        #expect(voice.vector == [1, 0])
        #expect(voice.seconds == 30)
        #expect(await c.voiceStatus().meetings == 1)
        #expect(try await c.setVoiceMatching(false).enabled == false)
        #expect(try await c.clearVoice() == VoiceStatus(enabled: false))
    }
}
