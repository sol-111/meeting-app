import Foundation
import MeetingDomain
@testable import MeetingEngine
import Testing
import TranscriptDomain

private func uid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n)) ?? UUID()
}

extension MeetingCoordinatorTests {
    @Test func 確定前の長い文は確定を待たずに行にし確定の文からは出した分を除く() async throws {
        let first = String(repeating: "あ", count: 70) + "、" + String(repeating: "い", count: 40)
        let full = first + "うえお。"
        let recognize: Recognize = { input, _ in
            AsyncThrowingStream { c in
                let task = Task {
                    var sent = false
                    for await chunk in input where !sent && level(of: chunk) == 5 {
                        sent = true
                        c.yield(.partial(first))
                        c.yield(.final(RecognizedText(start: chunk.start, end: chunk.start + 5, text: full)))
                    }
                    c.finish()
                }
                c.onTermination = { _ in task.cancel() }
            }
        }
        let mic = PushSource()
        let c = coordinator(mic: mic, remote: PushSource(), recognize: recognize)
        let stream = try await c.start(MeetingSetup(scene: .inPerson))
        let (events, watcher) = collect(stream)
        mic.push(at: 1, amplitude: 0.5, base: Self.base)
        let said: @Sendable () -> [String] = { events.values.compactMap { if case let .utterance(u) = $0 { u.text } else { nil } } }
        #expect(await eventually { said().count == 2 })
        #expect(said() == [String(repeating: "あ", count: 70) + "、", String(repeating: "い", count: 40) + "うえお。"])
        #expect(events.values.contains(.partial(.inPerson, String(repeating: "い", count: 40))))
        await c.stop(.user)
        await watcher.value
    }
}
