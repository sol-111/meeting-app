@preconcurrency import AVFAudio
import Foundation
import MeetingClient
import MeetingClientLive
import MeetingDomain
import MeetingEngine
import Testing
import TranscriptDomain

@Suite struct MeetingClientLiveTests {
    @Test func liveの値は未実装を報告せず置き場を読む() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MeetingClientLiveTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home").path
        let paths = MeetingPaths(
            meetings: root.appending(path: "meetings", directoryHint: .isDirectory),
            models: root.appending(path: "models", directoryHint: .isDirectory)
        )
        let meta = try MeetingStore(root: paths.meetings).create(setup: MeetingSetup(scene: .web), at: Date())

        let client = MeetingClient.live(MeetingCoordinator(environment: .live(paths: paths, home: home)))
        #expect(client.isRecording() == false)
        #expect(await client.meetings().map(\.id) == [meta.id])
        #expect(await client.customTags().isEmpty)
        #expect(try await client.addTag("定例") == ["定例"])
        #expect(await client.customTags() == ["定例"])
        #expect(await client.preferences() == MeetingPreferences(microphone: .auto))
        try await client.saveDetection(MeetingDetectionSettings(enabled: false))
        #expect(await client.preferences().detection == MeetingDetectionSettings(enabled: false))
        try await client.setSpeakerNames(meta.id, SpeakerNames([.me: "村本"]))
        #expect(await client.meetings().first?.meta.speakerNames == SpeakerNames([.me: "村本"]))
        #expect(await client.unfinished().isEmpty)
        #expect(await client.audioRetention() == AudioRetentionReport())
        #expect(await client.modelsReady() == false)
        let detail = await client.detail(meta.id)
        #expect(detail.meetingID == meta.id && detail.naming == .live)
        #expect(try await client.glossary() == Glossary())
        let glossary = Glossary(global: [GlossaryEntry(term: "Claude", variants: ["クロード"])])
        #expect(try await client.upsertGlossaryEntry(GlossaryEntry(term: "Claud"), .global, nil) == Glossary(global: [GlossaryEntry(term: "Claud")]))
        #expect(try await client.upsertGlossaryEntry(GlossaryEntry(term: "Claude", variants: ["クロード"]), .global, "Claud") == glossary)
        #expect(try await client.glossary() == glossary)
        #expect(try await client.removeGlossaryEntry("Claude", .global) == Glossary())
        #expect(await client.search(MeetingSearchQuery(text: "見積")).isEmpty)
        #expect(await client.chatHistory(meta.id).isEmpty)
        await #expect(throws: ChatFailure.emptyTranscript) { try await client.ask(meta.id, "q") }
        try await client.clearChat(meta.id)
        await #expect(throws: MeetingStore.Failure.notFound) { try await client.delete("2000-01-01_000000") }
        try await client.deletePermanently(meta.id)
        #expect(await client.meetings().isEmpty)
    }

    @Test func 置き場を渡して作った本物の口は未実装を報告せず空の置き場を読む() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MeetingClientLiveTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = MeetingClient.live(paths: MeetingPaths(
            meetings: root.appending(path: "meetings", directoryHint: .isDirectory),
            models: root.appending(path: "models", directoryHint: .isDirectory)
        ))
        #expect(client.isRecording() == false)
        #expect(await client.meetings().isEmpty)
        #expect(await client.transcript("none").isEmpty)
        await client.continueRecording()
        await client.stop()
        _ = await client.finalizeUpdates()
        await #expect(throws: (any Error).self) { try await client.discardAudio("none") }
        #expect(await client.meetings().isEmpty)
        await client.shutdown()
        #expect(client.isRecording() == false)
    }

    @Test func 終了の信号の口と音を確かめるは本体へつなぐ() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MeetingClientLiveTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = MeetingPaths(
            meetings: root.appending(path: "meetings", directoryHint: .isDirectory),
            models: root.appending(path: "models", directoryHint: .isDirectory)
        )
        var environment = MeetingCoordinator.Environment.live(paths: paths, home: root.appending(path: "home").path)
        environment.makeSource = { _, _ in UnopenableSource() }
        environment.outputLooksHFP = { false }
        let client = MeetingClient.live(MeetingCoordinator(environment: environment))
        #expect(client.closeForTermination() == nil)
        let report = try #require(await client.soundCheck(MeetingSetup(scene: .web)))
        #expect(report.result == .fail)
        #expect(report.items.first == SoundCheck.Item(.microphoneFailed(.microphoneUnavailable), .fail))
    }
}

final class UnopenableSource: AudioSource {
    func start(deliver: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void, event: @escaping @Sendable (AudioSourceEvent) -> Void) async throws(StartFailure) {
        throw .microphoneUnavailable
    }

    func stop() {}
}
