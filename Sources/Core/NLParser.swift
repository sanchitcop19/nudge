import Foundation

/// Result of parsing one quick-add string.
public struct ParsedReminder: Equatable, Codable {
    public var title: String
    public var notes: String = ""
    public var dueDate: Date?
    public var dueIsDateOnly: Bool = false
    public var recurrence: RecurrenceRule = .none
    public var priority: Priority = .none
    public var tags: [String] = []
    public var flagged: Bool = false
}

/// Pure natural-language quick-add parser. Grammar (kept small and documented
/// in the UI help line):
///   dates:  today | tomorrow | next week | <weekday> | next <weekday>
///   times:  9am | 9:30pm | 17:30 | noon | midnight   (no time => date-only)
///   recur:  every day/week/month/year | every <N> days/weeks/months/years |
///           every Monday | daily | weekly | monthly | yearly
///   marks:  #tag | !1 !2 !3 (high/med/low) | !high !med !low
///   `snooze 30m`-style durations are NOT part of quick-add (that grammar
///   belongs to the snooze sheet); generic `<duration>` words are ignored.
/// All date math uses the injected `now`/`calendar`, so tests never depend
/// on the wall clock. Matched phrases are stripped from the title.
public enum NLParser {
    private static let weekdayNames: [(names: [String], weekday: Int)] = [
        (["sunday", "sun"], 1),
        (["monday", "mon"], 2),
        (["tuesday", "tue", "tues"], 3),
        (["wednesday", "wed"], 4),
        (["thursday", "thu", "thur", "thurs"], 5),
        (["friday", "fri"], 6),
        (["saturday", "sat"], 7),
    ]

    public static func parse(_ input: String, now: Date, calendar: Calendar) -> ParsedReminder {
        // Single choke point for every capture boundary (quick-add, voice,
        // share, Siri, URL): bound the work and the stored title size.
        var text = CapturePolicy.cappedText(input)
        var result = ParsedReminder(title: "")

        // #tags
        result.tags = matches(pattern: "#([A-Za-z0-9_\\-]+)", in: text).map { $0[1] }
        text = replacing(pattern: "#[A-Za-z0-9_\\-]+", in: text)

        // !priority
        if let m = firstMatch(pattern: "!\\s*(1|2|3|high|med|medium|low)\\b", in: text) {
            switch m[1].lowercased() {
            case "1", "high": result.priority = .high
            case "2", "med", "medium": result.priority = .medium
            case "3", "low": result.priority = .low
            default: break
            }
            text = replacing(matched: m, in: text)
        }

        // Recurrence phrases (before plain weekday dates).
        result.recurrence = extractRecurrence(&text)

        // Times.
        let time = extractTime(&text)

        // Dates.
        let explicitDate = extractDate(&text, now: now, calendar: calendar)

        // Combine.
        var baseDate: Date?
        if let explicitDate {
            baseDate = explicitDate
        } else if result.recurrence.kind == .weekly, let weekday = result.recurrence.weekdays.first {
            baseDate = nextWeekday(weekday, onOrAfter: now, calendar: calendar, strictlyAfterTodayIfSame: false)
        } else if time != nil {
            baseDate = calendar.startOfDay(for: now)
        }

        if let baseDate {
            if let time {
                result.dueDate = combine(baseDate, hour: time.hour, minute: time.minute, calendar: calendar)
                result.dueIsDateOnly = false
            } else {
                result.dueDate = calendar.startOfDay(for: baseDate)
                result.dueIsDateOnly = true
            }
        }

        result.title = cleanupTitle(text)
        return result
    }

    // MARK: - Recurrence

    private static func extractRecurrence(_ text: inout String) -> RecurrenceRule {
        // every <N> <unit>
        if let m = firstMatch(pattern: "\\bevery\\s+(\\d+)\\s+(days?|weeks?|months?|years?)\\b", in: text) {
            let n = Int(m[1]) ?? 1
            let unitWord = m[2].lowercased()
            text = replacing(matched: m, in: text)
            if n == 1 {
                switch unitWord {
                case let w where w.hasPrefix("day"): return RecurrenceRule(kind: .daily)
                case let w where w.hasPrefix("week"): return RecurrenceRule(kind: .weekly)
                case let w where w.hasPrefix("month"): return RecurrenceRule(kind: .monthly)
                default: return RecurrenceRule(kind: .yearly)
                }
            }
            let unit: CustomUnit
            switch unitWord {
            case let w where w.hasPrefix("day"): unit = .day
            case let w where w.hasPrefix("week"): unit = .week
            case let w where w.hasPrefix("month"): unit = .month
            default: unit = .year
            }
            return RecurrenceRule(kind: .custom, interval: n, customUnit: unit)
        }
        // every other day/week/month/year
        if let m = firstMatch(pattern: "\\bevery\\s+other\\s+(day|week|month|year)\\b", in: text) {
            text = replacing(matched: m, in: text)
            switch m[1].lowercased() {
            case "day": return RecurrenceRule(kind: .custom, interval: 2, customUnit: .day)
            case "week": return RecurrenceRule(kind: .custom, interval: 2, customUnit: .week)
            case "month": return RecurrenceRule(kind: .custom, interval: 2, customUnit: .month)
            default: return RecurrenceRule(kind: .custom, interval: 2, customUnit: .year)
            }
        }
        // every <weekday>
        let weekdayAlt = weekdayNames.flatMap { $0.names }.sorted { $0.count > $1.count }.joined(separator: "|")
        if let m = firstMatch(pattern: "\\bevery\\s+(\(weekdayAlt))\\b", in: text) {
            let word = m[1].lowercased()
            let weekday = weekdayNum(for: word) ?? 2
            text = replacing(matched: m, in: text)
            return RecurrenceRule(kind: .weekly, weekdays: [weekday])
        }
        // every day/week/month/year
        if let m = firstMatch(pattern: "\\bevery\\s+(day|week|month|year)\\b", in: text) {
            text = replacing(matched: m, in: text)
            switch m[1].lowercased() {
            case "day": return RecurrenceRule(kind: .daily)
            case "week": return RecurrenceRule(kind: .weekly)
            case "month": return RecurrenceRule(kind: .monthly)
            default: return RecurrenceRule(kind: .yearly)
            }
        }
        // standalone adverbs
        if let m = firstMatch(pattern: "\\b(daily|weekly|monthly|yearly|annually)\\b", in: text) {
            let word = m[1].lowercased()
            text = replacing(matched: m, in: text)
            switch word {
            case "daily": return RecurrenceRule(kind: .daily)
            case "weekly": return RecurrenceRule(kind: .weekly)
            case "monthly": return RecurrenceRule(kind: .monthly)
            default: return RecurrenceRule(kind: .yearly)
            }
        }
        return .none
    }

    // MARK: - Time

    private static func extractTime(_ text: inout String) -> (hour: Int, minute: Int)? {
        if let m = firstMatch(pattern: "\\b(noon|midnight)\\b", in: text) {
            let word = m[1].lowercased()
            text = replacing(matched: m, in: text)
            return word == "noon" ? (12, 0) : (0, 0)
        }
        if let m = firstMatch(pattern: "\\b(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm)\\b", in: text) {
            var hour = Int(m[1]) ?? 0
            let minute = m.count > 2 && !m[2].isEmpty ? (Int(m[2]) ?? 0) : 0
            let meridiem = m[m.count - 1].lowercased()
            if meridiem == "pm", hour < 12 { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
            guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
            text = replacing(matched: m, in: text)
            return (hour, minute)
        }
        if let m = firstMatch(pattern: "\\b([01]?\\d|2[0-3]):([0-5]\\d)\\b", in: text) {
            let hour = Int(m[1]) ?? 0
            let minute = Int(m[2]) ?? 0
            text = replacing(matched: m, in: text)
            return (hour, minute)
        }
        return nil
    }

    // MARK: - Date

    private static func extractDate(_ text: inout String, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        if let m = firstMatch(pattern: "\\bnext\\s+week\\b", in: text) {
            text = replacing(matched: m, in: text)
            return calendar.date(byAdding: .day, value: 7, to: today)
        }
        if let m = firstMatch(pattern: "\\btoday\\b", in: text) {
            text = replacing(matched: m, in: text)
            return today
        }
        if let m = firstMatch(pattern: "\\btomorrow\\b", in: text) {
            text = replacing(matched: m, in: text)
            return calendar.date(byAdding: .day, value: 1, to: today)
        }
        let weekdayAlt = weekdayNames.flatMap { $0.names }.sorted { $0.count > $1.count }.joined(separator: "|")
        if let m = firstMatch(pattern: "\\b(next\\s+)?(\(weekdayAlt))\\b", in: text) {
            let isNext = m.count > 2 && !m[1].isEmpty
            let weekday = weekdayNum(for: m[m.count - 1].lowercased()) ?? 2
            text = replacing(matched: m, in: text)
            return nextWeekday(weekday, onOrAfter: now, calendar: calendar, strictlyAfterTodayIfSame: isNext)
        }
        return nil
    }

    /// Plain weekday names mean the next occurrence on/after today; "next
    /// Friday" said on a Friday means a week later (strictly after today).
    private static func nextWeekday(_ weekday: Int, onOrAfter ref: Date, calendar: Calendar, strictlyAfterTodayIfSame: Bool) -> Date {
        let today = calendar.startOfDay(for: ref)
        let todayWeekday = calendar.component(.weekday, from: today)
        var delta = (weekday - todayWeekday + 7) % 7
        if delta == 0 && strictlyAfterTodayIfSame { delta = 7 }
        return calendar.date(byAdding: .day, value: delta, to: today) ?? today
    }

    private static func weekdayNum(for word: String) -> Int? {
        for entry in weekdayNames where entry.names.contains(word) { return entry.weekday }
        return nil
    }

    private static func combine(_ base: Date, hour: Int, minute: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)
            ?? calendar.startOfDay(for: base).addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    private static func cleanupTitle(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, " ,;·-".contains(last) { t.removeLast() }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Regex helpers (NSRegularExpression, Foundation-only)

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func firstMatch(pattern: String, in text: String) -> [String]? {
        guard let re = regex(pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = re.firstMatch(in: text, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { i -> String in
            guard i < match.numberOfRanges, let r = Range(match.range(at: i), in: text) else { return "" }
            return String(text[r])
        }
    }

    private static func matches(pattern: String, in text: String) -> [[String]] {
        guard let re = regex(pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { i -> String in
                guard let r = Range(match.range(at: i), in: text) else { return "" }
                return String(text[r])
            }
        }
    }

    private static func replacing(pattern: String, in text: String) -> String {
        guard let re = regex(pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
    }

    /// Removes the full match (group 0) — the first case-insensitive
    /// occurrence of that exact matched text in the working string.
    private static func replacing(matched groups: [String], in text: String) -> String {
        guard !groups.isEmpty, !groups[0].isEmpty else { return text }
        if let range = text.range(of: groups[0], options: [.caseInsensitive]) {
            var result = text
            result.replaceSubrange(range, with: " ")
            return result
        }
        return text
    }
}
