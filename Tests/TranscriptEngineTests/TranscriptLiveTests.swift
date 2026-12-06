import Foundation
import Testing
import TranscriptDomain
import TranscriptEngine

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HQ_LIVE"] == "1"), .serialized)
struct TranscriptLiveTests {
    struct Line {
        var channel: Channel
        var voice: String
        var text: String
    }

    static let script: [Line] = [
        Line(channel: .me, voice: "Kyoko", text: "では定例を始めます。今日はリリースの日程を決めます"),
        Line(channel: .remote, voice: "Eddy", text: "開発は予定どおりで、十二月十五日なら間に合います"),
        Line(channel: .remote, voice: "Grandma", text: "テストは十二月十二日までに終えられる見込みです"),
        Line(channel: .me, voice: "Kyoko", text: "では、リリースは十二月十五日で決定とします"),
        Line(channel: .remote, voice: "Eddy", text: "承知しました。見積もりは金曜までに送ります"),
        Line(channel: .remote, voice: "Grandma", text: "テスト計画は来週の水曜までに共有します"),
    ]

    static let gapSeconds = 1.5

    static var modelRoot: URL {
        if let path = ProcessInfo.processInfo.environment["HQ_MODELS"] { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/bakupu-hq/models", isDirectory: true)
    }

    static func speak(_ line: Line, to url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", line.voice, "-o", url.path, line.text]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func 二人分の読み上げを自分と相手の2本に分けて流すと確定版の行と話者が出る() async throws {
        let temp = try TempRoot()
        let steps = LiveFinalizeSteps(modelRoot: Self.modelRoot)
        let clock = ContinuousClock()
        let loadStarted = clock.now
        try await steps.prepare()
        let loaded = clock.now - loadStarted

        var tracks: [Channel: [Float]] = [.me: [], .remote: []]
        var reference: [Channel: [ReferenceUtterance]] = [.me: [], .remote: []]
        for (index, line) in Self.script.enumerated() {
            let url = temp.url.appendingPathComponent("\(index).aiff")
            try Self.speak(line, to: url)
            let samples = try await steps.readAudio(url)
            let at = tracks.values.map(\.count).max() ?? 0
            for channel in tracks.keys {
                let pad = at - (tracks[channel]?.count ?? 0)
                tracks[channel, default: []] += [Float](repeating: 0, count: pad)
            }
            let start = Double(at) / FinalizePass.sampleRate
            tracks[line.channel, default: []] += samples
            tracks[line.channel, default: []] += [Float](repeating: 0, count: Int(Self.gapSeconds * FinalizePass.sampleRate))
            let end = start + Double(samples.count) / FinalizePass.sampleRate
            reference[line.channel, default: []].append(ReferenceUtterance(speaker: line.voice, start: start, end: end, text: line.text))
        }

        let started = clock.now
        var built: [FinalTranscript.Track] = []
        for channel in [Channel.me, .remote] {
            let samples = tracks[channel] ?? []
            let chunks = try await FinalizePass.chunks(samples, steps: steps)
            let texts = try await FinalizePass.transcribe(samples, chunks: chunks, steps: steps)
            let segments = channel.isNumbered ? try await steps.diarize(samples) : []
            built.append(FinalTranscript.Track(channel: channel, texts: texts, segments: segments))
        }
        let utterances = FinalTranscript.removingEcho(FinalTranscript.build(built))
        let elapsed = clock.now - started

        #expect(utterances.isEmpty == false)
        var summary = ["読み込み \(loaded)・② \(elapsed)・行 \(utterances.count)"]
        for channel in [Channel.me, .remote] {
            let lines = utterances.filter { $0.channel == channel }
            let said = (reference[channel] ?? []).map(\.text).joined()
            let heard = lines.map(\.text).joined()
            let cer = CharacterErrorRate.compute(reference: said, hypothesis: heard)
            #expect(lines.isEmpty == false, "\(channel)")
            #expect(cer.rate < 0.3, "\(channel): \(heard)")
            summary.append(String(format: "%@: 行 %d・文字の誤り率 %.1f%%", channel.rawValue, lines.count, cer.rate * 100))
        }
        let remote = utterances.filter { $0.channel == .remote }
        let numbers = Set(remote.compactMap(\.speaker.number))
        #expect(numbers.isEmpty == false)
        let truth = reference[.remote] ?? []
        let named = remote.map { u -> String in
            let overlap = truth.max { min($0.end, u.end) - max($0.start, u.start) < min($1.end, u.end) - max($1.start, u.start) }
            return "\(u.speaker.number.map(String.init) ?? "-")=\(overlap?.speaker ?? "?")"
        }
        summary.append("相手の話者 \(numbers.count)（番号=声: \(named.joined(separator: " "))）")
        summary += utterances.map { String(format: "[%6.2f] %@ %@", $0.start, $0.speaker.name(.final), $0.text) }

        if let out = ProcessInfo.processInfo.environment["HQ_LIVE_OUT"] {
            try summary.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
    }
}
