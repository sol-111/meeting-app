@preconcurrency import AVFAudio
import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain
import TranscriptEngine

/// ② の偽の段。音声の長さを 1 つの区間にし、経路ごとに決まった文を返す
final class FakeFinalizeSteps: FinalizeSteps {
    /// 取り消されたときのふるまい
    enum OnCancel: Sendable {
        /// 待ちから抜けて、次の確かめで止まる
        case respect
        /// 取り消されたら、取り消しではない失敗を投げる（モデルの処理がこうなることがある）
        case throwOther
        /// 取り消しに応じず、この秒数のあいだ戻らない
        case ignore(seconds: Double)
    }

    let failAt: FinalizeFailure?
    let onCancel: OnCancel
    private let prepared = Mutex(0)
    private let diarized = Mutex(0)
    private let languages = Mutex<[MeetingLanguage]>([])
    /// transcribe を呼ぶたびに順に返す文（尽きたら決まった文）
    private let script: Mutex<[[RecognizedText]]>
    /// 止めるまで待たせる（録音中に始めないことを見る）
    let gate: AsyncStream<Void>?

    init(failAt: FinalizeFailure? = nil, gate: AsyncStream<Void>? = nil, onCancel: OnCancel = .respect, script: [[RecognizedText]] = []) {
        self.failAt = failAt
        self.gate = gate
        self.onCancel = onCancel
        self.script = Mutex(script)
    }

    var prepareCount: Int { prepared.withLock { $0 } }
    var diarizeCount: Int { diarized.withLock { $0 } }
    var transcribedLanguages: [MeetingLanguage] { languages.withLock { $0 } }

    func prepare() async throws(FinalizeFailure) {
        prepared.withLock { $0 += 1 }
        if failAt == .modelsMissing { throw .modelsMissing }
        if case let .ignore(seconds) = onCancel {
            // 取り消しに応じない待ち
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                Thread { Thread.sleep(forTimeInterval: seconds); c.resume() }.start()
            }
            return
        }
        if let gate { for await _ in gate { break } }
        if case .throwOther = onCancel, Task.isCancelled { throw .modelLoad }
    }

    func readAudio(_ url: URL) async throws(FinalizeFailure) -> [Float] {
        do {
            let file = try AVAudioFile(forReading: url)
            return [Float](repeating: 0.1, count: Int(file.length))
        } catch {
            throw .audioUnreadable
        }
    }

    func speechSpans(_ samples: [Float]) async throws(FinalizeFailure) -> [TimeSpan] {
        [TimeSpan(start: 0, end: Double(samples.count) / 16_000)]
    }

    /// 呼ぶたびに台本を 1 つ取り、渡された最初の塊に置く（本物と同じく `FinalTranscript.place` で元の時刻に戻す）
    func transcribe(_ samples: [Float], chunks: [TimeSpan], language: MeetingLanguage) async throws(FinalizeFailure) -> [RecognizedText] {
        languages.withLock { $0.append(language) }
        if failAt == .transcription { throw .transcription }
        let next = script.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        guard let chunk = chunks.first else { return [] }
        return FinalTranscript.place(next ?? [RecognizedText(start: 0, end: 0.5, text: "<|ja|>確定した文")], in: chunk)
    }

    func diarize(_ samples: [Float]) async throws(FinalizeFailure) -> [SpeakerSegment] {
        diarized.withLock { $0 += 1 }
        return [SpeakerSegment(speaker: "S1", start: 0, end: 1)]
    }
}

/// テストから音を流す入り口
final class PushSource: AudioSource {
    private let deliver = Mutex<(@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?>(nil)
    private let event = Mutex<(@Sendable (AudioSourceEvent) -> Void)?>(nil)
    private let stopped = Mutex(false)
    private let entered = Mutex(false)
    let failure: StartFailure?
    /// 開ける前に待たせる（始めている途中を作る）
    let startGate: AsyncStream<Void>?
    /// 開けた直後に知らせるもの（本物のマイクは開けたときに使っている機器を知らせる）
    let onStart: [AudioSourceEvent]

    init(failure: StartFailure? = nil, startGate: AsyncStream<Void>? = nil, onStart: [AudioSourceEvent] = []) {
        self.failure = failure
        self.startGate = startGate
        self.onStart = onStart
    }

    var isStopped: Bool { stopped.withLock { $0 } }
    /// start に入ったか（開けている途中を待つため）
    var startEntered: Bool { entered.withLock { $0 } }

    func start(deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void, event: @escaping @Sendable (AudioSourceEvent) -> Void) async throws(StartFailure) {
        entered.withLock { $0 = true }
        if let startGate { for await _ in startGate { break } }
        if let failure { throw failure }
        self.deliver.withLock { $0 = deliver }
        self.event.withLock { $0 = event }
        for value in onStart { event(value) }
    }

    func stop() {
        stopped.withLock { $0 = true }
        deliver.withLock { $0 = nil }
        event.withLock { $0 = nil }
    }

    /// 入り口からの知らせ（機器の作り直しなど）を流す
    func send(_ value: AudioSourceEvent) {
        event.withLock { $0 }?(value)
    }

    /// 会議の開始から `at` 秒の位置に `amplitude` の音を置く
    func push(at seconds: Double, amplitude: Float, base: UInt64) {
        guard let buffer = toneBuffer(seconds: 0.5, amplitude: amplitude) else { return }
        let host = base + AVAudioTime.hostTime(forSeconds: seconds)
        deliver.withLock { $0 }?(buffer, host)
    }
}

/// 振幅ごとに決まった文を返す偽の認識（同じ振幅で続いた音 = 確定した発言 1 つ。認識へは 0.1 秒ずつ届く）
let scriptedRecognizer: Recognize = { input, _ in
    AsyncThrowingStream { c in
        let task = Task {
            var last: (level: Int, end: Double)?
            for await chunk in input {
                let end = chunk.start + Double(chunk.samples.count) / ChannelRecorder.sampleRate
                defer { last = (level(of: chunk), end) }
                if let last, last.level == level(of: chunk), abs(last.end - chunk.start) < 0.01 { continue }
                let text: String? = switch level(of: chunk) {
                case 3: "来週の水曜日までに回答します"
                case 5: "見積もりを作り直しますがいかがでしょうか"
                default: nil
                }
                if let text {
                    c.yield(.partial(text))
                    c.yield(.final(RecognizedText(start: chunk.start, end: chunk.start + 0.5, text: text)))
                }
            }
            c.finish()
        }
        c.onTermination = { _ in task.cancel() }
    }
}

/// 音のかたまりの振幅（10 倍して丸めた値）。周波数の変換は前の音の尾を次のかたまりの頭へ持ち越すので、終わりで見る
func level(of chunk: TimedSamples) -> Int {
    Int(((chunk.samples.last ?? 0) * 10).rounded())
}

/// 入力が終わってから `delay` 待って終わる認識（止めるときの仕上げが長い）。`hang` なら入力が終わっても終わらない
func slowRecognizer(delay: Duration, hang: Bool = false) -> Recognize {
    { input, _ in
        AsyncThrowingStream { c in
            let task = Task {
                for await _ in input {}
                if hang {
                    // 取り消しに応じない待ち
                    await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                        Thread { Thread.sleep(forTimeInterval: 5); k.resume() }.start()
                    }
                } else {
                    try? await Task.sleep(for: delay)
                }
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}

enum TestFailure: Error {
    case recognition
}

/// 進めてよい時計
final class TestClock: Sendable {
    private let current: Mutex<Date>
    init(_ start: Date) { current = Mutex(start) }
    var now: Date { current.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { current.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

@Suite struct FinalizeQueueTests {
    let temp: TempRoot
    let store: MeetingStore

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    /// 録音が済んだ会議（音声は 1 秒の無音）
    func recorded(_ scene: MeetingScene) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: scene), at: Date())
        meta.endedAt = Date()
        try store.save(meta)
        for track in AudioTrack.tracks(for: scene) {
            let recorder = try ChannelRecorder(track: track, fileURL: store.url(meta.id, track.file))
            recorder.append(try #require(toneBuffer(seconds: 1, amplitude: 0)), startSeconds: 0)
            recorder.close()
        }
        return meta
    }

    @Test func 済めば確定版を書き音声を消す() async throws {
        let meta = try recorded(.web)
        let steps = FakeFinalizeSteps()
        let queue = FinalizeQueue(store: store, steps: steps)
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(try store.meta(meta.id).finalize == .done)
        #expect(store.hasAudio(meta.id) == false)
        let utterances = try store.transcript(meta.id)
        // 自分の経路は話者分離にかけない
        #expect(utterances.map(\.speaker.displayName) == ["自分", "相手 1"])
        #expect(utterances.map(\.text) == ["確定した文", "確定した文"])
        #expect(steps.diarizeCount == 1)
        let text = String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self)
        #expect(text == "自分: 確定した文\n相手 1: 確定した文")
    }

    @Test func 名前を付けてあれば確定版のtranscript_txtは名前で書く() async throws {
        let meta = try recorded(.web)
        _ = try store.update(meta.id) { $0.speakerNames = SpeakerNames([SpeakerLabel(channel: .remote, number: 1): "山田"]) }
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps())
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "自分: 確定した文\n山田: 確定した文")
        // 発言の記録は番号のまま
        #expect(try store.transcript(meta.id).map(\.speaker.displayName) == ["自分", "相手 1"])
    }

    @Test func 失敗したら理由を残し音声と一を残す() async throws {
        let meta = try recorded(.inPerson)
        try store.appendLine(try TranscriptLog.line(Utterance(speaker: SpeakerLabel(channel: .inPerson, number: nil), start: 0, end: 1, text: "①")), to: meta.id, .liveTranscript)
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps(failAt: .transcription))
        let updates = Collected<FinalizeProgress>()
        let watcher = Task { for await u in queue.updates { updates.append(u) } }
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(try store.meta(meta.id).finalize == .failed(.transcription))
        #expect(store.hasAudio(meta.id))
        #expect(try store.transcript(meta.id).map(\.text) == ["①"])
        #expect(await eventually { updates.values.last?.state == .failed(.transcription) })
        watcher.cancel()
    }

    @Test func モデルが無ければ失敗() async throws {
        let meta = try recorded(.web)
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps(failAt: .modelsMissing))
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(try store.meta(meta.id).finalize == .failed(.modelsMissing))
    }

    @Test func 録音中は始めず止まったら1本ずつ進める() async throws {
        let first = try recorded(.inPerson)
        let second = try recorded(.inPerson)
        let steps = FakeFinalizeSteps()
        let queue = FinalizeQueue(store: store, steps: steps)
        await queue.setRecording(true)
        await queue.enqueue(first.id)
        await queue.enqueue(second.id)
        #expect(await queue.isRunning == false)
        #expect(await queue.pending == [first.id, second.id])
        #expect(try store.meta(first.id).finalize == .pending)
        await queue.setRecording(false)
        #expect(await eventually { (try? store.meta(second.id).finalize) == .done })
        #expect(try store.meta(first.id).finalize == .done)
    }

    @Test func 確定版からも回り込みを落とす() async throws {
        let meta = try recorded(.web)
        let echo = "来週の水曜日までに回答します"
        // マイク（先に呼ばれる）に相手の声の回り込みと自分の相づち、相手に同じ文
        let steps = FakeFinalizeSteps(script: [
            [RecognizedText(start: 0, end: 0.4, text: echo), RecognizedText(start: 0.5, end: 0.6, text: "はい")],
            [RecognizedText(start: 0, end: 0.4, text: echo)],
        ])
        let queue = FinalizeQueue(store: store, steps: steps)
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        let utterances = try store.transcript(meta.id)
        #expect(utterances.map(\.text) == [echo, "はい"])
        #expect(utterances.map(\.channel) == [.remote, .me])
    }

    @Test func 音声が無ければ失敗にして一を残す() async throws {
        let meta = try recorded(.inPerson)
        try store.appendLine(try TranscriptLog.line(Utterance(speaker: SpeakerLabel(channel: .inPerson, number: nil), start: 0, end: 1, text: "①")), to: meta.id, .liveTranscript)
        try store.deleteAudio(meta.id)
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps())
        await queue.enqueue(meta.id)
        await queue.waitUntilIdle()
        #expect(try store.meta(meta.id).finalize == .failed(.audioMissing))
        #expect(try store.transcript(meta.id).map(\.text) == ["①"])
        #expect((try? store.read(meta.id, .transcriptText)) == nil, "空で上書きしない")
    }

    @Test func 走っている会議と待っている会議は入れ直さない() async throws {
        let first = try recorded(.inPerson)
        let second = try recorded(.inPerson)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let steps = FakeFinalizeSteps(gate: gate)
        let queue = FinalizeQueue(store: store, steps: steps)
        await queue.enqueue(first.id)
        #expect(await eventually { (try? store.meta(first.id).finalize) == .running })
        await queue.enqueue(first.id)
        await queue.enqueue(second.id)
        await queue.enqueue(second.id)
        #expect(await queue.pending == [second.id])
        #expect(await queue.isBusy(first.id))
        #expect(await queue.isBusy(second.id))
        open.yield()
        open.yield()
        open.finish()
        #expect(await eventually { (try? store.meta(second.id).finalize) == .done })
        #expect(steps.prepareCount == 2)
        #expect(await queue.isBusy(first.id) == false)
    }

    @Test func 取り消しで別の失敗が来ても待ちに戻す() async throws {
        let meta = try recorded(.inPerson)
        let (gate, _) = AsyncStream<Void>.makeStream()
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps(gate: gate, onCancel: .throwOther))
        await queue.enqueue(meta.id)
        #expect(await eventually { (try? store.meta(meta.id).finalize) == .running })
        await queue.cancelAll()
        #expect(try store.meta(meta.id).finalize == .pending)
    }

    @Test func 終了のときは止まるのを上限まで待って戻る() async throws {
        let meta = try recorded(.inPerson)
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps(onCancel: .ignore(seconds: 3)))
        await queue.enqueue(meta.id)
        #expect(await eventually { (try? store.meta(meta.id).finalize) == .running })
        let started = ContinuousClock.now
        await queue.cancelAll(timeout: .milliseconds(100))
        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(try store.meta(meta.id).finalize == .pending)
    }

    @Test func 止めたら待ちに戻す() async throws {
        let meta = try recorded(.inPerson)
        let (gate, _) = AsyncStream<Void>.makeStream()
        let queue = FinalizeQueue(store: store, steps: FakeFinalizeSteps(gate: gate))
        await queue.enqueue(meta.id)
        #expect(await eventually { (try? store.meta(meta.id).finalize) == .running })
        await queue.cancelAll()
        #expect(try store.meta(meta.id).finalize == .pending)
        #expect(store.hasAudio(meta.id))
    }
}

@Suite struct MeetingCoordinatorTests {
    let temp: TempRoot
    let store: MeetingStore
    let clock = TestClock(Date(timeIntervalSince1970: 1_794_456_306))
    static let base: UInt64 = 1_000_000_000
    /// 回り込みの待ちを明けるのに時計を進め直す回数の上限（止め忘れの見張りの 10 分に届かない範囲）
    static let echoAdvanceAttempts = 20

    init() throws {
        temp = try TempRoot()
        store = temp.meetingStore()
    }

    func coordinator(
        mic: PushSource,
        remote: PushSource,
        steps: FakeFinalizeSteps = FakeFinalizeSteps(),
        claude: FakeClaude? = nil,
        recognize: @escaping Recognize = scriptedRecognizer,
        drainTimeout: Duration = MeetingCoordinator.recognitionDrainTimeout,
        models: ModelProvisioning = ModelProvisioning(ready: { false }, install: { _ throws(ModelInstallFailure) in throw .other }),
        chosen: Collected<MicrophoneChoice>? = nil,
        translator: MeetingTranslator = .unavailable,
        freeBytes: @escaping @Sendable (MeetingStore) -> Int64? = { $0.freeBytes() }
    ) -> MeetingCoordinator {
        let clock = self.clock
        let found: (path: String, environment: [String: String])? = claude == nil ? nil : ("/bin/claude", ["PATH": "/bin"])
        let resolve: @Sendable () -> (path: String, environment: [String: String])? = { found }
        let silent: AdvisorProcess = { _, _ in AsyncThrowingStream { $0.finish() } }
        let process: AdvisorProcess = claude?.process ?? silent
        let makeSource: @Sendable (AudioTrack, MicrophoneChoice) -> any AudioSource = { track, choice in
            if track == .mic { chosen?.append(choice) }
            return track == .mic ? mic : remote
        }
        return MeetingCoordinator(environment: MeetingCoordinator.Environment(
            store: store,
            now: { clock.now },
            hostNow: { Self.base },
            makeSource: makeSource,
            recognize: recognize,
            tick: { try await Task.sleep(for: .milliseconds(5)) },
            resolveClaude: resolve,
            homeDirectory: "/h",
            advisorProcess: process,
            finalizeSteps: steps,
            drainTimeout: drainTimeout,
            models: models,
            translator: translator,
            freeBytes: freeBytes,
            outputLooksHFP: { false }
        ))
    }

    func collect(_ stream: AsyncStream<MeetingEvent>) -> (Collected<MeetingEvent>, Task<Void, Never>) {
        let events = Collected<MeetingEvent>()
        return (events, Task { for await e in stream { events.append(e) } })
    }

    @Test func 音を確かめるは本番と同じ口で開いて数え閉じて合否を返し録音中は確かめない() async throws {
        let status = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)
        let mic = PushSource(onStart: [.microphone(status)])
        let remote = PushSource()
        let c = coordinator(mic: mic, remote: remote, freeBytes: { _ in 50_000_000_000 })
        let check = Task { await c.soundCheck(MeetingSetup(scene: .web)) }
        #expect(await eventually { remote.startEntered })
        await settle()
        for half in 0..<10 {
            mic.push(at: Double(half) / 2, amplitude: 0.3, base: Self.base)
            remote.push(at: Double(half) / 2, amplitude: 0, base: Self.base)
        }
        clock.advance(SoundCheck.seconds)
        let report = try #require(await check.value)
        #expect(mic.isStopped)
        #expect(remote.isStopped)
        #expect(report.items == [
            SoundCheck.Item(.microphoneOpened(status, sampleRate: 48_000), .pass),
            SoundCheck.Item(.remoteOpened(sampleRate: 48_000), .pass),
            SoundCheck.Item(.disk(50_000_000_000), .pass),
            SoundCheck.Item(.claudeMissing, .warn),
            SoundCheck.Item(.modelsMissing, .warn),
        ])
        #expect(store.list().isEmpty)

        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (_, watcher) = collect(stream)
        #expect(await c.soundCheck(MeetingSetup(scene: .inPerson)) == nil)
        await c.stop(.user)
        await watcher.value
    }

    @Test func 届く音が経過に足りなければ録れているかの印を赤にして理由を流す() async throws {
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        clock.advance(HealthWatch.warmup + 1)
        #expect(await eventually { events.values.contains { if case .health = $0 { true } else { false } } })
        mic.push(at: HealthWatch.warmup + 1, amplitude: 0.5, base: Self.base)
        clock.advance(HealthWatch.interval)
        let bad: @Sendable (MeetingEvent) -> Bool = { event in
            guard case let .health(health) = event else { return false }
            return health.level == .bad && health.issues.contains { $0.issue.kind == .frameRate && $0.issue.track == .mic }
        }
        #expect(await eventually { events.values.contains(where: bad) })
        await c.stop(.user)
        await watcher.value
    }

    @Test func 録音中は30秒ごとに録った時刻を書きディスクの空きが減れば知らせる() async throws {
        let free = Mutex<Int64>(50_000_000_000)
        let c = coordinator(mic: PushSource(), remote: PushSource(), freeBytes: { _ in free.withLock { $0 } })
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        let id = try #require(store.list().first?.id)
        clock.advance(RecordingCheckpoint.interval)
        let checked = clock.now
        #expect(await eventually { (try? store.meta(id).recordedUntil) == checked })
        free.withLock { $0 = 500_000_000 }
        clock.advance(RecordingCheckpoint.interval)
        #expect(await eventually { events.values.contains(.problem(.diskSpaceLow(.low))) })
        #expect(c.isRecording)
        await c.stop(.user)
        await watcher.value
        #expect(events.values.filter { $0 == .problem(.diskSpaceLow(.low)) }.count == 1)
    }

    @Test(.disabled("Swift 6.3.1 で全部のテストと一緒に走らせると終わらなくなる（このテストだけを走らせると通る）。直すまで止めておく"))
    func 主スレッドが固まっても録音と文字起こしの書き込みは続き終了の信号の口でファイルを閉じる() async throws {
        let blocked = DispatchSemaphore(value: 0)
        let entered = Mutex(false)
        // swiftlint:disable:next dispatch_queue
        DispatchQueue.main.async { // 主スレッドを固めるには、主スレッドの列に待つ仕事を積むしかない
            entered.withLock { $0 = true }
            blocked.wait()
        }
        defer { blocked.signal() }
        #expect(await eventually { entered.withLock { $0 } })
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        let id = try #require(store.list().first?.id)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        mic.push(at: 2, amplitude: 0.9, base: Self.base)
        #expect(await eventually { ((try? store.read(id, .liveTranscript))?.isEmpty == false) })
        clock.advance(5)
        #expect(c.closeForTermination() == id)
        #expect(mic.isStopped)
        #expect(c.isRecording == false)
        let meta = try store.meta(id)
        #expect(meta.endedAt == clock.now)
        #expect(meta.recordedUntil == clock.now)
        #expect(c.closeForTermination() == nil)
        await c.stop(.user)
        await watcher.value
        #expect(events.values.last == .stopped(.user))
    }

    @Test func 認識が失敗したら新しい流れで始め直し発言を続けて拾う() async throws {
        let calls = CallCounter()
        let failingOnce: Recognize = { input, context in
            calls.increment()
            if calls.value == 1 {
                return AsyncThrowingStream { $0.finish(throwing: TestFailure.recognition) }
            }
            return scriptedRecognizer(input, context)
        }
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(), recognize: failingOnce)
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        #expect(await eventually { calls.value == 2 })
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.contains(.problem(.recognitionFailed(.mic))) == false)
    }

    @Test func 自動検出の設定は録音を始めて開始の選択を残しても消えない() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let off = MeetingDetectionSettings(enabled: false, apps: [.zoom])
        try await c.saveDetection(off)
        #expect(c.preferences() == MeetingPreferences(detection: off))
        let stream = try await c.start(MeetingSetup(scene: .inPerson, microphone: .builtIn))
        let (_, watcher) = collect(stream)
        await c.stop(.user)
        await watcher.value
        #expect(c.preferences() == MeetingPreferences(microphone: .builtIn, detection: off))
    }

    @Test func 認識が始め直しても失敗し続けたら止まったと知らせる() async throws {
        let calls = CallCounter()
        let failing: Recognize = { _, _ in
            calls.increment()
            return AsyncThrowingStream { $0.finish(throwing: TestFailure.recognition) }
        }
        let c = coordinator(mic: PushSource(), remote: PushSource(), recognize: failing)
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        #expect(await eventually { events.values.contains(.problem(.recognitionFailed(.mic))) })
        #expect(calls.value == MeetingCoordinator.recognitionRestarts + 1)
        #expect(c.isRecording)
        await c.stop(.user)
        await watcher.value
    }

    @Test func 二経路を録り回り込みを落として書き起こし止めたら二を済ませる() async throws {
        let mic = PushSource(), remote = PushSource()
        let c = coordinator(mic: mic, remote: remote)
        let stream = try await c.start(MeetingSetup(scene: .web))
        #expect(c.isRecording)
        let (events, watcher) = collect(stream)
        // 相手の声がマイクに回り込む
        remote.push(at: 1, amplitude: 0.3, base: Self.base)
        mic.push(at: 1, amplitude: 0.3, base: Self.base)
        // 自分の発言
        mic.push(at: 3, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance(let u) = $0 { u.channel == .remote } else { false } } })
        // マイク側は待ってから出す。マイクの発言が回り込みの待ちに入る前に時計を進めると、進めた時刻から待ち直すので、
        // 出るまで少しずつ進め直す（1 回だけ進めると、認識が遅い回に待ちが明けず落ちていた）
        var mine = false
        for _ in 0..<Self.echoAdvanceAttempts where !mine {
            clock.advance(EchoGate.holdSeconds + 1)
            mine = await eventually(timeout: .milliseconds(500)) {
                events.values.contains { if case .utterance(let u) = $0 { u.channel == .me } else { false } }
            }
        }
        #expect(mine)
        await c.stop(.user)
        await watcher.value
        #expect(c.isRecording == false)
        #expect(mic.isStopped && remote.isStopped)

        let utterances = events.values.compactMap { if case .utterance(let u) = $0 { u } else { nil } }
        #expect(utterances.map(\.text) == ["来週の水曜日までに回答します", "見積もりを作り直しますがいかがでしょうか"])
        #expect(utterances.map(\.channel) == [.remote, .me])
        #expect(events.values.contains(.partial(.me, "見積もりを作り直しますがいかがでしょうか")))
        #expect(events.values.last == .stopped(.user))
        guard case let .started(meta) = events.values.first else {
            Issue.record("始まりが流れていない")
            return
        }
        #expect(try store.transcript(meta.id).count == 2)
        let saved = try store.meta(meta.id)
        #expect(saved.endedAt != nil)
        // ② が済み、音声が消える
        await c.finalizer.waitUntilIdle()
        #expect(await eventually { (try? store.meta(meta.id).finalize) == .done })
        #expect(store.hasAudio(meta.id) == false)
    }

    @Test func 同時に1つだけ() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        await #expect(throws: StartFailure.alreadyRecording) { _ = try await c.start(MeetingSetup(scene: .web)) }
        await c.stop(.user)
        for await _ in stream {}
    }

    @Test func マイクを開けなければ始めず会議フォルダを残さない() async throws {
        let c = coordinator(mic: PushSource(failure: .microphoneDenied), remote: PushSource())
        await #expect(throws: StartFailure.microphoneDenied) { _ = try await c.start(MeetingSetup(scene: .web)) }
        #expect(c.isRecording == false)
        #expect(store.list().isEmpty)
    }

    @Test func 相手の音を取れなければマイクだけで続ける() async throws {
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(failure: .microphoneUnavailable))
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        #expect(await eventually { events.values.contains(.problem(.remoteUnavailable)) })
        await c.stop(.user)
        await watcher.value
        guard case let .started(meta) = events.values.first else {
            Issue.record("始まりが流れていない")
            return
        }
        #expect(FileManager.default.fileExists(atPath: try store.url(meta.id, .audioRemote).path) == false)
    }

    @Test func 対面は回り込みを待たずに出す() async throws {
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        mic.push(at: 0, amplitude: 0.3, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance(let u) = $0 { u.channel == .inPerson } else { false } } })
        await c.stop(.user)
        await watcher.value
    }

    @Test func 十分無音なら確認し答えが無ければ止める() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        clock.advance(RecordingWatchdog.silenceLimit)
        #expect(await eventually { events.values.contains(.askContinue(.silence)) })
        await c.continueRecording()
        clock.advance(RecordingWatchdog.answerLimit)
        await settle()
        #expect(events.values.contains(.stopped(.noAnswer)) == false)
        clock.advance(RecordingWatchdog.silenceLimit)
        #expect(await eventually { events.values.filter { $0 == .askContinue(.silence) }.count == 2 })
        clock.advance(RecordingWatchdog.answerLimit)
        #expect(await eventually { events.values.contains(.stopped(.noAnswer)) })
        // 失敗しても固まらないように止めてから待つ
        await c.stop(.user)
        await watcher.value
    }

    @Test func 止めている途中のアプリの終了はその停止が終わるまで待つ() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource(), recognize: slowRecognizer(delay: .milliseconds(300)))
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        guard case let .started(meta) = try #require(await eventually { events.values.first != nil } ? events.values.first : nil) else {
            Issue.record("始まりが流れていない")
            return
        }
        let userStop = Task { await c.stop(.user) }
        // 人の停止が認識の仕上げを待っている間に終了する
        #expect(await eventually { await c.isStopInProgress })
        await c.shutdown()
        // 終了が戻った時点で、録音は止まり記録も書き終えている
        #expect(c.isRecording == false)
        #expect(try store.meta(meta.id).endedAt != nil)
        await userStop.value
        await watcher.value
        #expect(events.values.filter { if case .stopped = $0 { true } else { false } } == [.stopped(.user)])
    }

    @Test func 始めている途中の二本目は断り途中の停止は始め終えてから止める() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let mic = PushSource(startGate: gate)
        let c = coordinator(mic: mic, remote: PushSource())
        let first = Task { try await c.start(MeetingSetup(scene: .inPerson)) }
        // マイクを開けている途中
        #expect(await eventually { mic.startEntered })
        await #expect(throws: StartFailure.alreadyRecording) { _ = try await c.start(MeetingSetup(scene: .inPerson)) }
        let stopper = Task { await c.stop(.user) }
        #expect(await eventually { await c.pendingStopsWhileStarting == 1 })
        open.yield()
        open.finish()
        let stream = try await first.value
        await stopper.value
        var seen: [MeetingEvent] = []
        for await event in stream { seen.append(event) }
        #expect(seen.first.map { if case .started = $0 { true } else { false } } == true)
        #expect(seen.last == .stopped(.user))
        #expect(c.isRecording == false)
        #expect(store.list().count == 1)
    }

    @Test func 別の会議のidの停止は今の録音を止めない() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (_, watcher) = collect(stream)
        await c.stop(.user, meetingID: "2000-01-01_000000")
        #expect(c.isRecording)
        await c.stop(.user)
        await watcher.value
        #expect(c.isRecording == false)
    }

    @Test func 認識の仕上げが終わらなくても上限で止める() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource(), recognize: slowRecognizer(delay: .zero, hang: true), drainTimeout: .milliseconds(100))
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        let started = ContinuousClock.now
        await c.stop(.user)
        #expect(ContinuousClock.now - started < .seconds(2))
        await watcher.value
        #expect(events.values.last == .stopped(.user))
    }

    @Test func スリープの知らせの中で入り口を止めファイルを閉じる() async throws {
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        c.prepareForSleep()
        // 待たずに（同期で）止まっている
        #expect(mic.isStopped)
        await watcher.value
        #expect(events.values.last == .stopped(.sleep))
        #expect(c.isRecording == false)
    }

    @Test func 書き込みの失敗は経路ごとに最初の1回だけ知らせる() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        await c.writeFailed(.mic, 1)
        await c.writeFailed(.mic, 2)
        await c.writeFailed(.remote, 1)
        await c.stop(.user)
        await watcher.value
        let problems = events.values.compactMap { if case let .problem(p) = $0 { p } else { nil } }
        #expect(problems == [.writeFailed(.mic, count: 1), .writeFailed(.remote, count: 1)])
    }

    @Test func 相手の音が届かなければ知らせる() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        clock.advance(RemoteSilenceWatch.limit)
        #expect(await eventually { events.values.contains { if case .remoteSilent = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
    }

    @Test func 入り口の作り直しを知らせマイクを諦めたら止め相手を諦めたらマイクだけで続ける() async throws {
        let mic = PushSource(), remote = PushSource()
        let c = coordinator(mic: mic, remote: remote)
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        remote.send(.rebuilt)
        remote.send(.lost)
        remote.send(.failed)
        mic.send(.rebuilt)
        mic.send(.lost)
        #expect(await eventually { events.values.filter { if case .problem = $0 { true } else { false } }.count == 5 })
        // 相手の経路が変わったあとの無音は、許可ではなく機器の変化の案内にする
        clock.advance(RemoteSilenceWatch.limit)
        #expect(await eventually { events.values.contains(.remoteSilent(.deviceChanged)) })
        #expect(c.isRecording)
        mic.send(.failed)
        await watcher.value
        let problems = events.values.compactMap { if case let .problem(p) = $0 { p } else { nil } }
        // 2 つの経路の知らせは別々に届くので、経路をまたいだ順は決まらない。経路ごとの順だけを見る
        let remoteProblems: [MeetingProblem] = [.remoteRebuilt, .remoteLost, .remoteUnavailable]
        #expect(problems.filter { remoteProblems.contains($0) } == [.remoteRebuilt, .remoteLost, .remoteUnavailable])
        #expect(problems.filter { !remoteProblems.contains($0) } == [.inputRebuilt, .inputLost])
        #expect(events.values.last == .stopped(.failure))
        #expect(c.isRecording == false)
    }

    @Test func 相手の音を同じ機器で開き直したら知らせず無音の案内を機器の変化にする() async throws {
        let mic = PushSource(), remote = PushSource()
        let c = coordinator(mic: mic, remote: remote)
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        remote.send(.reopenedSameDevice)
        mic.send(.reopenedSameDevice)
        clock.advance(RemoteSilenceWatch.limit)
        #expect(await eventually { events.values.contains(.remoteSilent(.deviceChanged)) })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.contains { if case .problem = $0 { true } else { false } } == false)
    }

    @Test func マイクの音が戻らない知らせと戻った知らせを流し相手の音の分は流さない() async throws {
        let mic = PushSource(), remote = PushSource()
        let c = coordinator(mic: mic, remote: remote)
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (events, watcher) = collect(stream)
        remote.send(.silent)
        remote.send(.resumed)
        mic.send(.silent)
        #expect(await eventually { events.values.contains(.microphoneSilent) })
        mic.send(.resumed)
        #expect(await eventually { events.values.contains(.microphoneResumed) })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.filter { $0 == .microphoneSilent || $0 == .microphoneResumed } == [.microphoneSilent, .microphoneResumed])
        #expect(events.values.contains { if case .problem = $0 { true } else { false } } == false)
    }

    @Test func 選んだマイクで入り口を作り次の会議へ残し使っているマイクを始めた知らせのあとに流す() async throws {
        let builtIn = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: false)
        let hfp = MicrophoneStatus(name: "MacBook Pro のマイク", transport: .builtIn, pinned: true, headsetHFP: true)
        let mic = PushSource(onStart: [.microphone(builtIn)])
        let remote = PushSource()
        let chosen = Collected<MicrophoneChoice>()
        let c = coordinator(mic: mic, remote: remote, chosen: chosen)
        #expect(c.preferences() == MeetingPreferences(microphone: .auto))
        let stream = try await c.start(MeetingSetup(scene: .web, microphone: .builtIn))
        let (events, watcher) = collect(stream)
        #expect(chosen.values == [.builtIn])
        #expect(c.preferences() == MeetingPreferences(microphone: .builtIn))
        // 入り口は録音の状態ができる前に知らせうる。始めた知らせのあとに必ず流れる
        #expect(await eventually { events.values.contains(.microphone(builtIn)) })
        let startedIndex = events.values.firstIndex { if case .started = $0 { true } else { false } }
        let micIndex = events.values.firstIndex(of: .microphone(builtIn))
        #expect(startedIndex != nil && micIndex != nil && (startedIndex ?? 0) < (micIndex ?? 0))
        mic.send(.microphone(hfp))
        #expect(await eventually { events.values.contains(.microphone(hfp)) })
        let usb = MicrophoneStatus(name: "USB", transport: .usb, pinned: false, headsetHFP: false)
        remote.send(.microphone(usb))
        mic.send(.rebuilt)
        #expect(await eventually { events.values.contains(.problem(.inputRebuilt)) })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.contains(.microphone(usb)) == false)
    }

    @Test func 無音の確認は声が戻ったら取り下げを知らせる() async throws {
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        clock.advance(RecordingWatchdog.silenceLimit)
        #expect(await eventually { events.values.contains(.askContinue(.silence)) })
        // 1 秒ぶんの声（大きさの知らせは 1 秒ごと）
        mic.push(at: 0, amplitude: 0.5, base: Self.base)
        mic.push(at: 0.5, amplitude: 0.5, base: Self.base)
        mic.push(at: 1.0, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains(.askWithdrawn) })
        await c.stop(.user)
        await watcher.value
    }

    @Test func 流れを捨てると録音を止める() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let task = Task { () -> Void in
            do {
                let stream = try await c.start(MeetingSetup(scene: .inPerson))
                for await _ in stream {}
            } catch {
                Issue.record("始められない: \(error)")
            }
        }
        #expect(await eventually { c.isRecording })
        task.cancel()
        #expect(await eventually { c.isRecording == false })
    }

    @Test func 録音ではclaudeを1度も起動しない() async throws {
        let mic = PushSource(), remote = PushSource()
        let fake = FakeClaude { _, _ in [FakeClaude.initLine(tools: []), FakeClaude.result("{}")] }
        let c = coordinator(mic: mic, remote: remote, claude: fake)
        let stream = try await c.start(MeetingSetup(scene: .web, tags: ["acme"]))
        let (events, watcher) = collect(stream)
        remote.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
        await settle()
        await c.stop(.user)
        await watcher.value
        await c.finalizer.waitUntilIdle()
        #expect(fake.recorded.isEmpty)
    }

    @Test func claudeが見つからなくても録音は始める() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (_, watcher) = collect(stream)
        #expect(store.list().count == 1)
        await c.stop(.user)
        await watcher.value
    }

    /// 音声を `seconds` 秒ぶん書いた会議（記録は `change` で変える）
    func leftover(seconds: Double, _ change: (inout MeetingMeta) -> Void) throws -> MeetingMeta {
        var meta = try store.create(setup: MeetingSetup(scene: .inPerson), at: clock.now)
        change(&meta)
        try store.save(meta)
        let recorder = try ChannelRecorder(track: .mic, fileURL: store.url(meta.id, .audioMic))
        recorder.append(try #require(toneBuffer(seconds: seconds, amplitude: 0)), startSeconds: 0)
        recorder.close()
        return meta
    }

    @Test func 録音中や二の途中に落ちた会議は記録を直して二の待ちに戻し録音を止めたら二を回す() async throws {
        let crashed = try leftover(seconds: 5) { $0.endedAt = nil }
        let interrupted = try leftover(seconds: 1) { meta in
            meta.endedAt = meta.startedAt
            meta.finalize = .running
        }
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        #expect(await eventually { events.values.first.map { if case .started = $0 { true } else { false } } ?? false })
        #expect(await c.unfinished().isEmpty)
        #expect(Set(await c.finalizer.pending) == [crashed.id, interrupted.id])
        let fixed = try store.meta(crashed.id)
        let ended = try #require(fixed.endedAt)
        // 記録の時刻は秒の単位で書く（音声は約 5 秒。変換の立ち上がりで少し短い）
        #expect((4...5).contains(ended.timeIntervalSince(crashed.startedAt)))
        #expect(try store.meta(interrupted.id).finalize == .pending)
        #expect(store.hasAudio(crashed.id))
        await c.stop(.user)
        await watcher.value
        await c.finalizer.waitUntilIdle()
        for id in [crashed.id, interrupted.id] {
            #expect(try store.meta(id).finalize == .done)
            #expect(store.exists(id, .transcript))
        }
    }

    @Test func 終了の合図で止まった会議は音声が残り次の起動で二が回る() async throws {
        let killed = try leftover(seconds: 2) { $0.endedAt = nil }
        let relaunched = coordinator(mic: PushSource(), remote: PushSource())
        #expect(await relaunched.unfinished().isEmpty)
        await relaunched.finalizer.waitUntilIdle()
        #expect(try store.meta(killed.id).finalize == .done)
        #expect(store.exists(killed.id, .transcript))
        #expect(store.hasAudio(killed.id) == false)
    }

    @Test func 二が失敗した会議は待ちに戻さず案内に残す() async throws {
        let failed = try leftover(seconds: 1) { meta in
            meta.endedAt = meta.startedAt
            meta.finalize = .failed(.transcription)
        }
        let c = coordinator(mic: PushSource(), remote: PushSource())
        #expect(await c.unfinished().map(\.id) == [failed.id])
        #expect(await c.finalizer.pending.isEmpty)
        #expect(await c.finalizer.isRunning == false)
        #expect(store.hasAudio(failed.id))
    }

    @Test func 録音中と二の待ちか途中の会議は消せず音声も消せない() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let c = coordinator(mic: PushSource(), remote: PushSource(), steps: FakeFinalizeSteps(gate: gate))
        let waiting = try leftover(seconds: 1) { $0.endedAt = $0.startedAt }
        await c.refinalize(waiting.id)
        #expect(await eventually { (try? store.meta(waiting.id).finalize) == .running })
        await #expect(throws: MeetingStore.Failure.busy) { try await c.delete(waiting.id) }
        await #expect(throws: MeetingStore.Failure.busy) { try await c.discardAudio(waiting.id) }
        #expect(store.hasAudio(waiting.id))
        // 録音中の会議
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        #expect(await eventually { events.values.first != nil })
        guard case let .started(meta) = events.values.first else {
            Issue.record("始まりが流れていない")
            return
        }
        await #expect(throws: MeetingStore.Failure.busy) { try await c.delete(meta.id) }
        await #expect(throws: MeetingStore.Failure.busy) { try await c.discardAudio(meta.id) }
        await c.stop(.user)
        await watcher.value
        open.finish()
        await c.finalizer.waitUntilIdle()
        // 済んだら消せる
        #expect(await eventually { await c.finalizer.isBusy(meta.id) == false })
        try await c.delete(meta.id)
        #expect(try store.list().contains { $0.id == meta.id } == false)
    }

    @Test func 二の待ちか途中で音声が無くなった会議は音声が無いという失敗に直す() async throws {
        let waiting = try leftover(seconds: 1) { $0.endedAt = $0.startedAt }
        let interrupted = try leftover(seconds: 1) { meta in
            meta.endedAt = nil
            meta.finalize = .running
        }
        let done = try leftover(seconds: 1) { meta in
            meta.endedAt = meta.startedAt
            meta.finalize = .done
        }
        for id in [waiting.id, interrupted.id, done.id] { try store.deleteAudio(id) }
        let c = coordinator(mic: PushSource(), remote: PushSource())
        #expect(await c.unfinished().isEmpty)
        #expect(await c.finalizer.pending.isEmpty)
        #expect(try store.meta(waiting.id).finalize == .failed(.audioMissing))
        #expect(try store.meta(interrupted.id).finalize == .failed(.audioMissing))
        #expect(try store.meta(interrupted.id).endedAt == interrupted.startedAt)
        #expect(try store.meta(done.id).finalize == .done)
    }

    @Test func 済んでいない会議の音声を消す() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let failed = try leftover(seconds: 1) { meta in
            meta.endedAt = meta.startedAt
            meta.finalize = .failed(.transcription)
        }
        #expect(await c.unfinished().map(\.id) == [failed.id])
        try await c.discardAudio(failed.id)
        #expect(store.hasAudio(failed.id) == false)
        #expect(await c.unfinished().isEmpty)
        await #expect(throws: MeetingStore.Failure.invalidID) { try await c.discardAudio("../x") }
    }

    @Test func 期限の近い音声を案内し案内してから期限を過ぎた音声を消す() async throws {
        let day: TimeInterval = 24 * 3600
        let old = try leftover(seconds: 1) { meta in
            meta.endedAt = meta.startedAt
            meta.finalize = .failed(.transcription)
        }
        let c = coordinator(mic: PushSource(), remote: PushSource())
        // 6 日たった: 案内する（まだ消さない）
        clock.advance(6 * day)
        let first = await c.applyAudioRetention()
        #expect(first.expiring == [old.id: old.startedAt.addingTimeInterval(7 * day)])
        #expect(first.deleted.isEmpty)
        #expect(try store.meta(old.id).audioNoticeAt == clock.now)
        #expect(store.hasAudio(old.id))
        // 7 日たった: 消す（書き起こしの記録は残る）
        clock.advance(day)
        let second = await c.applyAudioRetention()
        #expect(second.deleted == [old.id])
        #expect(store.hasAudio(old.id) == false)
        #expect(try store.meta(old.id).finalize == .failed(.transcription))
    }

    @Test func モデルを置く進み具合を流し済んだか失敗で閉じる() async throws {
        let installed = Mutex(false)
        let ok = ModelProvisioning(ready: { installed.withLock { $0 } }, install: { progress throws(ModelInstallFailure) in
            progress(.downloading(model: 1, models: 1, done: 1, total: 2))
            installed.withLock { $0 = true }
        })
        let c = coordinator(mic: PushSource(), remote: PushSource(), models: ok)
        #expect(c.modelsReady() == false)
        var seen: [ModelInstallProgress] = []
        for await p in c.installModels() { seen.append(p) }
        #expect(seen == [.downloading(model: 1, models: 1, done: 1, total: 2), .finished])
        #expect(c.modelsReady())

        let failing = coordinator(mic: PushSource(), remote: PushSource(), models: ModelProvisioning(ready: { false }, install: { _ throws(ModelInstallFailure) in throw .hashMismatch }))
        var failed: [ModelInstallProgress] = []
        for await p in failing.installModels() { failed.append(p) }
        #expect(failed == [.failed(.hashMismatch)])
    }

    @Test func モデルを置けなかった理由を分ける() {
        #expect(ModelProvisioning.failure(ModelStore.Failure.hashMismatch(path: "a")) == .hashMismatch)
        #expect(ModelProvisioning.failure(ModelStore.Failure.disallowedHost("x")) == .disallowedHost)
        #expect(ModelProvisioning.failure(ModelStore.Failure.httpStatus(500)) == .network)
        #expect(ModelProvisioning.failure(ModelStore.Failure.busy) == .busy)
        #expect(ModelProvisioning.failure(ModelStore.Failure.unsafePath("..")) == .other)
        #expect(ModelProvisioning.failure(URLError(.notConnectedToInternet)) == .network)
        struct Other: Error {}
        #expect(ModelProvisioning.failure(Other()) == .other)
    }

    @Test func 本物のモデルの口は置き場が空なら置かれていないと答える() throws {
        let live = ModelProvisioning.live(store: ModelStore(root: temp.url.appending(path: "Models")))
        #expect(live.ready() == false)
    }

    @Test func タグを作ると置き場に残り同じ名前は増やさない() throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        #expect(c.customTags().isEmpty)
        #expect(try c.addTag(" 定例 ") == ["定例"])
        #expect(try c.addTag("採用") == ["定例", "採用"])
        #expect(try c.addTag("定例") == ["定例", "採用"])
        #expect(c.customTags() == ["定例", "採用"])
        #expect(throws: MeetingStore.Failure.invalidTag) { try c.addTag("  ") }
        // タグの置き場は会議の一覧に混ざらない
        #expect(store.list().isEmpty)
    }

    @Test func 話者に名前を付けるとtranscript_txtを名前で作り直す() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        // 自分の名前は設定（全部の会議で共通）。会議ごとに付けた自分の名前は使わない
        try store.updatePreferences { $0.selfName = "村本" }
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        let lines = [
            Utterance(speaker: .me, start: 0, end: 1, text: "はい"),
            Utterance(speaker: SpeakerLabel(channel: .remote, number: 1), start: 1, end: 2, text: "どうも"),
            Utterance(speaker: SpeakerLabel(channel: .remote, number: 2), start: 2, end: 3, text: "よろしく"),
        ]
        try store.write(Data(try lines.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        try store.write(Data("古い".utf8), to: meta.id, .transcriptText)

        let names = SpeakerNames([.me: "別の名前", SpeakerLabel(channel: .remote, number: 1): "山田"])
        try await c.setSpeakerNames(meta.id, names)
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "村本: はい\n山田: どうも\n相手 2: よろしく")
        #expect(try store.meta(meta.id).speakerNames.names == names.names)

        // 名前を外せば元の呼び名に戻る（自分は設定の名前のまま）
        try await c.setSpeakerNames(meta.id, SpeakerNames())
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "村本: はい\n相手 1: どうも\n相手 2: よろしく")
        try store.updatePreferences { $0.selfName = nil }
        try await c.setSpeakerNames(meta.id, SpeakerNames())
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "自分: はい\n相手 1: どうも\n相手 2: よろしく")
    }

    @Test func 文字起こしを直すと読む所すべてに効き二のやり直しでも残り読めない直しは断る() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        let remote1 = SpeakerLabel(channel: .remote, number: 1)
        let remote2 = SpeakerLabel(channel: .remote, number: 2)
        let lines = [
            Utterance(speaker: .me, start: 0, end: 1, text: "はい"),
            Utterance(speaker: remote1, start: 1, end: 2, text: "どーも"),
            Utterance(speaker: remote2, start: 2, end: 3, text: "よろしく"),
        ]
        try store.write(Data(try lines.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)

        _ = try await c.editTranscript(meta.id, .text(lines[1].id, "どうも"))
        let data = try await c.editTranscript(meta.id, .merge(from: remote2, into: remote1))
        #expect(data.lines.map(\.utterance.text) == ["はい", "どうも", "よろしく"])
        #expect(data.lines.map(\.utterance.speaker) == [.me, remote1, remote1])
        #expect(data.editedLines == [lines[1].id, lines[2].id])
        #expect(try store.transcript(meta.id, source: .final).map(\.text) == ["はい", "どうも", "よろしく"])
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "自分: はい\n相手 1: どうも\n相手 1: よろしく")
        #expect(try store.rawTranscript(meta.id, source: .final).map(\.text) == ["はい", "どーも", "よろしく"])

        let redone = [
            Utterance(speaker: .me, start: 0, end: 1, text: "はい"),
            Utterance(speaker: remote2, start: 1.1, end: 2, text: "どーも"),
        ]
        try store.write(Data(try redone.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .transcript)
        let after = await c.detail(meta.id)
        #expect(after.lines.map(\.utterance.text) == ["はい", "どうも"])
        #expect(after.unanchoredEdits == 1)

        await #expect(throws: TranscriptEditRefusal.notFound) { try await c.editTranscript(meta.id, .text(UUID(), "x")) }
        await #expect(throws: TranscriptEditRefusal.rejected(.otherChannel)) { try await c.editTranscript(meta.id, .speaker(redone[1].id, .me)) }
        try store.write(Data("{".utf8), to: meta.id, .transcriptEdits)
        await #expect(throws: TranscriptEditRefusal.unreadable) { try await c.editTranscript(meta.id, .text(redone[1].id, "x")) }
        #expect(try store.transcript(meta.id, source: .final).map(\.text) == ["はい", "どーも"])
    }

    @Test func 確定版が無ければ一から名前で作り直す() async throws {
        let c = coordinator(mic: PushSource(), remote: PushSource())
        let meta = try store.create(setup: MeetingSetup(scene: .web), at: clock.now)
        let lines = [
            Utterance(speaker: .me, start: 0, end: 1, text: "はい"),
            Utterance(speaker: SpeakerLabel(channel: .remote, number: nil), start: 1, end: 2, text: "どうも"),
        ]
        try store.write(Data(try lines.map(TranscriptLog.line).joined(separator: "\n").utf8), to: meta.id, .liveTranscript)
        try store.updatePreferences { $0.selfName = "村本" }
        try await c.setSpeakerNames(meta.id, SpeakerNames())
        #expect(String(decoding: try store.read(meta.id, .transcriptText), as: UTF8.self) == "村本: はい\n相手: どうも")
    }

    @Test func 録音中の会議には名前を付けない() async throws {
        let mic = PushSource(), remote = PushSource()
        let c = coordinator(mic: mic, remote: remote)
        let stream = try await c.start(MeetingSetup(scene: .web))
        let (_, watcher) = collect(stream)
        let id = try #require(await c.meetings().first?.id)
        await #expect(throws: MeetingStore.Failure.busy) { try await c.setSpeakerNames(id, SpeakerNames([.me: "村本"])) }
        await c.stop(.user)
        await watcher.value
    }

    @Test func 読めないタグの置き場は空として扱う() throws {
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.tagsURL)
        #expect(store.customTags().isEmpty)
    }

    @Test func 読めない開始の選択は既定にし書けなければ投げる() throws {
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.preferencesURL)
        #expect(store.preferences() == MeetingPreferences())
        let blocked = MeetingStore(root: store.preferencesURL.appending(path: "nested"))
        #expect(throws: MeetingStore.Failure.write) { try blocked.savePreferences(MeetingPreferences(microphone: .builtIn)) }
    }
}
