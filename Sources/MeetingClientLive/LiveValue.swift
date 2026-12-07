import Foundation
import MeetingClient
import MeetingDomain
import MeetingEngine

extension MeetingClient {
    public static func live(paths: MeetingPaths) -> MeetingClient {
        let coordinator = MeetingCoordinator(environment: .live(paths: paths))
        coordinator.observeSleep()
        return .live(coordinator)
    }

    public static func live(_ coordinator: MeetingCoordinator, watch: MeetingAppWatch = .live()) -> MeetingClient {
        MeetingClient(
            start: { setup in try await coordinator.start(setup) },
            stop: { await coordinator.stop(.user) },
            continueRecording: { await coordinator.continueRecording() },
            isRecording: { coordinator.isRecording },
            closeForTermination: { coordinator.closeForTermination() },
            soundCheck: { setup in await coordinator.soundCheck(setup) },
            meetings: { await coordinator.meetings() },
            transcript: { id in await coordinator.transcript(id) },
            delete: { id in try await coordinator.moveToTrash(id) },
            deletePermanently: { id in try await coordinator.delete(id, permanently: true) },
            finalizeUpdates: { coordinator.finalizer.updates },
            refinalize: { id in await coordinator.refinalize(id) },
            discardAudio: { id in try await coordinator.discardAudio(id) },
            unfinished: { await coordinator.unfinished() },
            audioRetention: { await coordinator.applyAudioRetention() },
            modelsReady: { coordinator.modelsReady() },
            installModels: { coordinator.installModels() },
            customTags: { coordinator.customTags() },
            preferences: { coordinator.preferences() },
            saveDetection: { settings in try await coordinator.saveDetection(settings) },
            saveHotkeys: { settings in try await coordinator.saveHotkeys(settings) },
            saveFloatingWhileRecording: { on in try await coordinator.saveFloatingWhileRecording(on) },
            meetingApps: { watch.activity() },
            addTag: { name in try coordinator.addTag(name) },
            setSpeakerNames: { id, names in try await coordinator.setSpeakerNames(id, names) },
            detail: { id in await coordinator.detail(id) },
            editTranscript: { id, change in try await coordinator.editTranscript(id, change) },
            glossary: { try coordinator.glossary() },
            upsertGlossaryEntry: { entry, scope, previous in
                try await coordinator.updateGlossary { $0.upserting(entry, in: scope, replacing: previous) }
            },
            removeGlossaryEntry: { term, scope in try await coordinator.updateGlossary { $0.removing(term, in: scope) } },
            moveGlossaryEntry: { term, from, to in try await coordinator.updateGlossary { $0.moving(term, from: from, to: to) } },
            restoreGlossary: { previous in try await coordinator.updateGlossary { $0.restoring(previous) } },
            glossaryCandidates: { id in coordinator.glossaryCandidates(id) },
            findGlossaryCandidates: { id in try await coordinator.findGlossaryCandidates(id) },
            importGlossaryCandidates: { id, picks, scope in try await coordinator.importGlossaryCandidates(id, picks, scope: scope) },
            revertGlossaryImport: { id, picks, scope, previous in
                try await coordinator.revertGlossaryImport(id, picks, scope: scope, previous: previous)
            },
            ignoreGlossaryCandidate: { wrong in try coordinator.ignoreGlossaryCandidate(wrong) },
            setTitle: { id, title in try await coordinator.setTitle(id, title) },
            search: { query in await coordinator.search(query) },
            chatHistory: { id in await coordinator.chatHistory(id) },
            ask: { id, question in try await coordinator.ask(id, question: question) },
            clearChat: { id in try await coordinator.clearChat(id) },
            translationReadiness: { language in await coordinator.translationReadiness(language) },
            translateDetail: { id in try await coordinator.translateDetail(id) },
            voiceStatus: { await coordinator.voiceStatus() },
            setVoiceMatching: { on in try await coordinator.setVoiceMatching(on) },
            clearVoice: { try await coordinator.clearVoice() },
            enrollVoice: {
                let (stream, continuation) = AsyncStream.makeStream(of: VoiceEnrollEvent.self)
                let task = Task {
                    let result = await coordinator.enrollVoice { continuation.yield(.progress($0)) }
                    continuation.yield(.finished(result))
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
                return stream
            },
            saveSelfName: { name in try await coordinator.saveSelfName(name) },
            avatar: { coordinator.avatar() },
            saveAvatar: { jpeg in try coordinator.saveAvatar(jpeg) },
            removeAvatar: { try coordinator.removeAvatar() },
            shutdown: { await coordinator.shutdown() }
        )
    }
}
