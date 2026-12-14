import Foundation

/// Bounds for untrusted capture input (share sheet, Siri/Shortcuts, URL
/// scheme, voice, quick-add, file importer). Generous limits: normal use
/// never reaches them; they exist so a hostile or accidental oversized
/// payload cannot exhaust memory/disk or spam the store. Pure value logic
/// so every bound is unit-testable without a UI.
public enum CapturePolicy {
    /// Max characters of raw capture text accepted at any boundary.
    public static let maxTextLength = 10_000
    /// Max characters of a reminder title produced by capture parsing.
    public static let maxTitleLength = 500
    /// Max characters of notes carried by a parsed candidate.
    public static let maxNotesLength = 10_000
    /// Max tags kept from one capture.
    public static let maxTags = 50
    /// Max characters per tag kept from one capture.
    public static let maxTagLength = 64
    /// Max pending candidates retained in the share inbox; oldest drop first.
    public static let maxInboxPending = 100
    /// Max bytes for one imported attachment file.
    public static let maxAttachmentBytes = 25_000_000
    /// Capture dedupe window: an identical title+due captured again within
    /// this span is treated as a repeat submission, not a new reminder.
    public static let dedupeWindow: TimeInterval = 5 * 60

    /// Whitespace-collapsed, lowercased title used for dedupe comparison.
    public static func normalizedTitleKey(_ title: String) -> String {
        title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    /// True when a reminder with the same normalized title and due date was
    /// already created within the dedupe window before `now`.
    public static func isDuplicate(title: String, dueDate: Date?, in reminders: [Reminder], now: Date) -> Bool {
        let key = normalizedTitleKey(title)
        guard !key.isEmpty else { return false }
        return reminders.contains { reminder in
            guard reminder.dueDate == dueDate, normalizedTitleKey(reminder.title) == key else { return false }
            let age = now.timeIntervalSince(reminder.createdAt)
            return age >= 0 && age < dedupeWindow
        }
    }

    public static func truncated(_ text: String, limit: Int) -> String {
        guard limit >= 0, text.count > limit else { return limit >= 0 ? text : "" }
        return String(text.prefix(limit))
    }

    public static func cappedText(_ text: String) -> String {
        truncated(text, limit: maxTextLength)
    }

    public static func cappedTitle(_ title: String) -> String {
        truncated(title, limit: maxTitleLength)
    }

    /// Applies every capture bound to a parsed candidate (title/notes/tags).
    public static func cappedParsed(_ parsed: ParsedReminder) -> ParsedReminder {
        var result = parsed
        result.title = cappedTitle(result.title)
        result.notes = truncated(result.notes, limit: maxNotesLength)
        result.tags = result.tags.prefix(maxTags).map { truncated($0, limit: maxTagLength) }
        return result
    }

    /// First-wins query-item collection. Never traps on duplicate keys
    /// (unlike `Dictionary(uniqueKeysWithValues:)`), which a hostile URL
    /// could otherwise use to crash the app on open.
    public static func firstWinsQueryItems(_ items: [URLQueryItem]) -> [String: String] {
        var result: [String: String] = [:]
        for item in items {
            guard let value = item.value, result[item.name] == nil else { continue }
            result[item.name] = value
        }
        return result
    }

    /// The URL capture path is exactly `nudge://add?...`; any other host
    /// (e.g. the widget's `nudge://today`) must not create reminders.
    public static func isAddURL(_ url: URL) -> Bool {
        url.scheme == "nudge" && url.host == "add"
    }
}
