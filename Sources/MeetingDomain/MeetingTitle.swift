import Foundation

public enum MeetingTitle {
    public static let maxLength = 80

    public static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let flat = raw.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !flat.isEmpty else { return nil }
        return String(flat.prefix(maxLength))
    }

    public static func display(_ meta: MeetingMeta, minutesTitle: String?, timeZone: TimeZone = .current) -> String {
        if let title = normalize(meta.title) { return title }
        if let title = normalize(minutesTitle) { return title }
        if let file = normalize(meta.importedFrom) { return file }
        return date(meta.startedAt, timeZone: timeZone)
    }

    public static func date(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
