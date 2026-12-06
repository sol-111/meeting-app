public enum FinalizeFailure: String, Error, Codable, Equatable, Sendable, CaseIterable {
    case modelsMissing
    case modelLoad
    case audioUnreadable
    case audioMissing
    case transcription
    case diarization
    case write
    case cancelled
}
