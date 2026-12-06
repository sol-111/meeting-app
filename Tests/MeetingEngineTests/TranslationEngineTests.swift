import Foundation
import MeetingDomain
@testable import MeetingEngine
import Synchronization
import Testing
import TranscriptDomain
import Translation

final class FakeTranslator: Sendable {
    private let calls = Mutex<[(texts: [String], language: MeetingLanguage)]>([])
    let readiness: TranslationReadiness
    let failure: TranslationFailure?

    init(readiness: TranslationReadiness = .installed, failure: TranslationFailure? = nil) {
        self.readiness = readiness
        self.failure = failure
    }

    var translatedTexts: [String] { calls.withLock { $0.flatMap(\.texts) } }
    var languages: [MeetingLanguage] { calls.withLock { $0.map(\.language) } }
    var callCount: Int { calls.withLock { $0.count } }

    var translator: MeetingTranslator {
        MeetingTranslator(
            readiness: { [readiness] _ in readiness },
            translate: { [self] texts, language throws(TranslationFailure) in
                calls.withLock { $0.append((texts, language)) }
                if let failure { throw failure }
                return texts.map { "訳:\($0)" }
            }
        )
    }
}

final class TranslationGate: Sendable {
    private let calls = Mutex(0)
    private let opened = Mutex(false)

    var callCount: Int { calls.withLock { $0 } }

    func open() {
        opened.withLock { $0 = true }
    }

    var translator: MeetingTranslator {
        MeetingTranslator(
            readiness: { _ in .installed },
            translate: { [self] texts, _ throws(TranslationFailure) in
                calls.withLock { $0 += 1 }
                while !opened.withLock({ $0 }) {
                    do {
                        try await Task.sleep(for: .milliseconds(5))
                    } catch {
                        await Task.yield()
                    }
                }
                return texts.map { "訳:\($0)" }
            }
        )
    }
}

extension MeetingCoordinatorTests {
    @Test func 訳を出す会議は確定した発言ごとに訳して知らせ訳のファイルに足す() async throws {
        let fake = FakeTranslator()
        let languages = Collected<MeetingLanguage>()
        let recognize: Recognize = { input, context in
            languages.append(context.language)
            return scriptedRecognizer(input, context)
        }
        let mic = PushSource()
        let steps = FakeFinalizeSteps()
        let c = coordinator(mic: mic, remote: PushSource(), steps: steps, recognize: recognize, translator: fake.translator)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, language: .english, translate: true))
        let (events, watcher) = collect(stream)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .translation = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
        await c.finalizer.waitUntilIdle()

        #expect(languages.values.first == .english)
        #expect(steps.transcribedLanguages.allSatisfy { $0 == .english })
        #expect(steps.transcribedLanguages.isEmpty == false)
        let utterance = try #require(events.values.compactMap { if case let .utterance(u) = $0 { u } else { nil } }.first)
        let line = TranslatedLine(id: utterance.id, text: "訳:\(utterance.text)")
        #expect(events.values.contains(.translation(line)))
        #expect(fake.languages == [.english])
        let id = try #require(store.list().first?.id)
        #expect(store.translations(id, source: .live) == [utterance.id: line.text])
        #expect(store.preferences() == MeetingPreferences(language: .english, translate: true))
    }

    @Test func 言語のデータが無ければ訳さず録音は続ける() async throws {
        let fake = FakeTranslator(readiness: .needsDownload)
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(), translator: fake.translator)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, translate: true))
        let (events, watcher) = collect(stream)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
        #expect(fake.callCount == 0)
        #expect(events.values.contains { if case .translation = $0 { true } else { false } } == false)
    }

    @Test func 訳せなければ一度だけ知らせて文字起こしは続ける() async throws {
        let fake = FakeTranslator(failure: .failed)
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(), translator: fake.translator)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, translate: true))
        let (events, watcher) = collect(stream)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        mic.push(at: 3, amplitude: 0.3, base: Self.base)
        #expect(await eventually { fake.callCount == 2 })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.filter { $0 == .problem(.translationFailed) }.count == 1)
        #expect(events.values.filter { if case .utterance = $0 { true } else { false } }.count == 2)
    }

    @Test func 会議の画面ではまだ訳していない行だけを訳して足す() async throws {
        let meta = try store.create(setup: MeetingSetup(scene: .inPerson, language: .english, translate: true), at: clock.now)
        let first = Utterance(speaker: SpeakerLabel(channel: .inPerson, number: 1), start: 2, end: 3, text: "Second")
        let second = Utterance(speaker: SpeakerLabel(channel: .inPerson, number: 1), start: 0, end: 1, text: "First")
        let blank = Utterance(speaker: SpeakerLabel(channel: .inPerson, number: 1), start: 4, end: 5, text: " ")
        try store.write(Data(try [first, second, blank].map { try TranscriptLog.line($0) + "\n" }.joined().utf8), to: meta.id, .transcript)
        try store.appendLine(TranslationLog.line(TranslatedLine(id: first.id, text: "二番目")), to: meta.id, .translation)
        let fake = FakeTranslator()
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: fake.translator)

        let detail = await c.detail(meta.id)
        #expect(detail.language == .english)
        #expect(detail.translates)
        #expect(detail.translations == [first.id: "二番目"])

        let translated = try await c.translateDetail(meta.id)
        #expect(fake.translatedTexts == ["First"])
        #expect(translated == [first.id: "二番目", second.id: "訳:First"])
        #expect(store.translations(meta.id, source: .final) == translated)
        #expect(try await c.translateDetail(meta.id) == translated)
        #expect(fake.callCount == 1)
    }

    @Test func 会議の画面の訳は言語のデータが無ければ断り会議が無ければ見つからない() async throws {
        let meta = try store.create(setup: MeetingSetup(scene: .inPerson, translate: true), at: clock.now)
        let line = Utterance(speaker: .me, start: 0, end: 1, text: "来週までに出します")
        try store.appendLine(TranscriptLog.line(line), to: meta.id, .liveTranscript)
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: FakeTranslator(readiness: .needsDownload).translator)
        await #expect(throws: TranslationFailure.notInstalled) { try await c.translateDetail(meta.id) }
        await #expect(throws: TranslationFailure.notFound) { try await c.translateDetail("2000-01-01_000000") }
        #expect(await c.translationReadiness(.japanese) == .needsDownload)

        let failing = coordinator(mic: PushSource(), remote: PushSource(), translator: FakeTranslator(failure: .failed).translator)
        await #expect(throws: TranslationFailure.failed) { try await failing.translateDetail(meta.id) }
        #expect(store.translations(meta.id, source: .live).isEmpty)
    }

    func finalTranscript(_ texts: [String], setup: MeetingSetup = MeetingSetup(scene: .inPerson, language: .english, translate: true)) throws -> (MeetingMeta, [Utterance]) {
        let meta = try store.create(setup: setup, at: clock.now)
        let utterances = texts.enumerated().map { Utterance(speaker: .me, start: Double($0.offset), end: Double($0.offset) + 1, text: $0.element) }
        try store.write(Data(try utterances.map { try TranscriptLog.line($0) + "\n" }.joined().utf8), to: meta.id, .transcript)
        return (meta, utterances)
    }

    @Test func 会議の画面の訳は重ねて頼んでも1度だけ訳し同じ行を2度足さない() async throws {
        let (meta, utterances) = try finalTranscript(["One", "Two"])
        let gate = TranslationGate()
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: gate.translator)
        async let first = c.translateDetail(meta.id)
        #expect(await eventually { gate.callCount == 1 })
        async let second = c.translateDetail(meta.id)
        try await Task.sleep(for: .milliseconds(50))
        gate.open()
        let expected = [utterances[0].id: "訳:One", utterances[1].id: "訳:Two"]
        #expect(try await first == expected)
        #expect(try await second == expected)
        #expect(gate.callCount == 1)
        let written = String(decoding: try store.read(meta.id, .translation), as: UTF8.self)
        #expect(written.split(separator: "\n").count == 2)
    }

    @Test func 会議の画面の訳は取り消されたら書かずに止める() async throws {
        let (meta, _) = try finalTranscript(Array(repeating: "Line", count: MeetingCoordinator.translationBatch + 1))
        let gate = TranslationGate()
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: gate.translator)
        let run = Task { try await c.translateDetail(meta.id) }
        #expect(await eventually { gate.callCount == 1 })
        run.cancel()
        gate.open()
        await #expect(throws: TranslationFailure.cancelled) { try await run.value }
        #expect(gate.callCount == 1)
        #expect(store.translations(meta.id, source: .final).isEmpty)
    }

    @Test func 訳している会議を消すと訳を止めて待ってから消す() async throws {
        let (meta, _) = try finalTranscript(["One"])
        let gate = TranslationGate()
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: gate.translator)
        let run = Task { try await c.translateDetail(meta.id) }
        #expect(await eventually { gate.callCount == 1 })
        let deleting = Task { try await c.delete(meta.id) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.exists(meta.id, .meta))
        gate.open()
        try await deleting.value
        await #expect(throws: TranslationFailure.cancelled) { try await run.value }
        #expect(store.exists(meta.id, .meta) == false)
    }

    @Test func 録音中の会議の画面の訳は断らずにある訳を返し止めている途中なら止め終えてから訳す() async throws {
        let gate = TranslationGate()
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(), translator: gate.translator)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, translate: true))
        let (events, watcher) = collect(stream)
        let id = try #require(store.list().first?.id)
        #expect(try await c.translateDetail(id).isEmpty)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { gate.callCount == 1 })
        let stopping = Task { await c.stop(.user) }
        #expect(await eventually { await c.isStopInProgress })
        let translating = Task { try await c.translateDetail(id) }
        try await Task.sleep(for: .milliseconds(50))
        gate.open()
        await stopping.value
        await watcher.value
        let utterance = try #require(events.values.compactMap { if case let .utterance(u) = $0 { u } else { nil } }.first)
        let translated = try await translating.value
        #expect(translated.isEmpty == false)
        #expect(store.translations(id, source: .live) == [utterance.id: "訳:\(utterance.text)"])
    }

    @Test func 止めるときに打ち切った訳は訳せなかったと知らせない() async throws {
        let mic = PushSource()
        let hanging = MeetingTranslator(
            readiness: { _ in .installed },
            translate: { _, _ throws(TranslationFailure) in
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    throw .failed
                }
                return []
            }
        )
        let c = coordinator(mic: mic, remote: PushSource(), drainTimeout: .milliseconds(100), translator: hanging)
        let stream = try await c.start(MeetingSetup(scene: .inPerson, translate: true))
        let (events, watcher) = collect(stream)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        #expect(await eventually { events.values.contains { if case .utterance = $0 { true } else { false } } })
        await c.stop(.user)
        await watcher.value
        #expect(events.values.contains(.problem(.translationFailed)) == false)
        #expect(events.values.last == .stopped(.user))
    }

    @Test func 議事録を読めなくても今の文字起こしを訳し対応しない言語は入れる案内にしない() async throws {
        let (meta, utterances) = try finalTranscript(["One"])
        try store.write(Data("{".utf8), to: meta.id, .minutes)
        let fake = FakeTranslator()
        let c = coordinator(mic: PushSource(), remote: PushSource(), translator: fake.translator)
        #expect(try await c.translateDetail(meta.id) == [utterances[0].id: "訳:One"])

        let (other, _) = try finalTranscript(["Two"])
        let unsupported = coordinator(mic: PushSource(), remote: PushSource(), translator: FakeTranslator(readiness: .unsupported).translator)
        await #expect(throws: TranslationFailure.unsupported) { try await unsupported.translateDetail(other.id) }
    }

    @Test func 訳のファイルの読めない行は飛ばす() throws {
        let meta = try store.create(setup: MeetingSetup(scene: .inPerson), at: clock.now)
        let id = UUID()
        try store.write(Data("{\n\(try TranslationLog.line(TranslatedLine(id: id, text: "訳")))\n".utf8), to: meta.id, .liveTranslation)
        #expect(store.translations(meta.id, source: .live) == [id: "訳"])
        #expect(store.translations(meta.id, source: .final).isEmpty)
    }
}

@Suite struct TranslationReadinessMappingTests {
    @Test func 入っていれば訳せる対応していれば入れる案内対応しなければ入れるボタンを出さない() {
        #expect(TranslationReadiness(LanguageAvailability.Status.installed) == .installed)
        #expect(TranslationReadiness(LanguageAvailability.Status.supported) == .needsDownload)
        #expect(TranslationReadiness(LanguageAvailability.Status.unsupported) == .unsupported)
    }
}
