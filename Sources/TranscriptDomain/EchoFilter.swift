import Foundation

public enum EchoFilter {
    public static let minCharacters = 6
    public static let timeToleranceSeconds = 1.0
    public static let similarityThreshold = 0.7

    public static func isEcho(_ mic: Utterance, remote: [Utterance]) -> Bool {
        let micText = Array(TextFold.fold(mic.text, dropPunctuation: true))
        guard micText.count >= minCharacters else { return false }
        let overlapping = remote
            .filter { $0.start - timeToleranceSeconds < mic.end && mic.start < $0.end + timeToleranceSeconds }
            .sorted { $0.start < $1.start }
        guard !overlapping.isEmpty else { return false }
        let remoteText = Array(TextFold.fold(overlapping.map(\.text).joined(), dropPunctuation: true))
        return similarity(micText, within: remoteText) >= similarityThreshold
    }

    public static func filter(mic: [Utterance], remote: [Utterance]) -> [Utterance] {
        mic.filter { !$0.channel.isMicrophone || !isEcho($0, remote: remote) }
    }

    static func similarity(_ mic: [Character], within remote: [Character]) -> Double {
        guard !mic.isEmpty else { return 0 }
        guard !remote.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: remote.count + 1)
        var current = [Int](repeating: 0, count: remote.count + 1)
        for i in 1...mic.count {
            current[0] = i
            for j in 1...remote.count {
                let cost = mic[i - 1] == remote[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = previous.reduce(Int.max, min)
        return max(0, 1 - Double(distance) / Double(mic.count))
    }
}
