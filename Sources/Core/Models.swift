import Foundation

// MARK: - Priority / recurrence value types

public enum Priority: String, Codable, CaseIterable, Equatable {
    case none, low, medium, high
    public var label: String {
        switch self {
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

public enum RecurrenceKind: String, Codable, Equatable {
    case none, daily, weekly, monthly, yearly, custom
}

public enum CustomUnit: String, Codable, Equatable, CaseIterable {
    case day, week, month, year
}

/// Weekday numbers follow Foundation's Calendar: 1 = Sunday ... 7 = Saturday.
public struct RecurrenceRule: Codable, Equatable {
    public var kind: RecurrenceKind
    public var interval: Int
    public var weekdays: [Int]
    public var endDate: Date?
    public var customUnit: CustomUnit

    public init(kind: RecurrenceKind = .none, interval: Int = 1, weekdays: [Int] = [],
                endDate: Date? = nil, customUnit: CustomUnit = .day) {
        self.kind = kind
        self.interval = max(1, interval)
        self.weekdays = weekdays
        self.endDate = endDate
        self.customUnit = customUnit
    }

    public static let none = RecurrenceRule()

    public var isRepeating: Bool { kind != .none }

    /// Singular/plural human summary used in rows and the editor.
    public var summary: String {
        switch kind {
        case .none: return "Never"
        case .daily: return interval == 1 ? "Every day" : "Every \(interval) days"
        case .weekly:
            let base = interval == 1 ? "Every week" : "Every \(interval) weeks"
            if weekdays.isEmpty { return base }
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            let days = weekdays.sorted().map { names[max(1, min(7, $0)) - 1] }.joined(separator: ", ")
            return "\(base) · \(days)"
        case .monthly: return interval == 1 ? "Every month" : "Every \(interval) months"
        case .yearly: return interval == 1 ? "Every year" : "Every \(interval) years"
        case .custom:
            let unit = customUnit.rawValue
            return interval == 1 ? "Every \(unit)" : "Every \(interval) \(unit)s"
        }
    }

    /// Next due date strictly after `current`, or nil when the rule does not
    /// repeat or the next occurrence would fall after `endDate`
    /// (an occurrence exactly on `endDate` is still allowed).
    public func nextDue(from current: Date, calendar: Calendar) -> Date? {
        guard isRepeating else { return nil }
        let step = max(1, interval)
        var result: Date?
        switch kind {
        case .none:
            return nil
        case .daily:
            result = calendar.date(byAdding: .day, value: step, to: current)
        case .weekly:
            result = Self.nextWeekly(from: current, interval: step, weekdays: weekdays, calendar: calendar)
        case .monthly:
            // Calendar.date(byAdding:) clamps the day to the last day of the
            // target month (Jan 31 + 1 month -> Feb 28/29), which is the
            // documented end-of-month behaviour.
            result = calendar.date(byAdding: .month, value: step, to: current)
        case .yearly:
            // Feb 29 + 1 year clamps to Feb 28 in non-leap years.
            result = calendar.date(byAdding: .year, value: step, to: current)
        case .custom:
            let component: Calendar.Component
            switch customUnit {
            case .day: component = .day
            case .week: component = .weekOfYear
            case .month: component = .month
            case .year: component = .year
            }
            result = calendar.date(byAdding: component, value: step, to: current)
        }
        guard let result else { return nil }
        if let endDate, result > endDate { return nil }
        return result
    }

    private static func nextWeekly(from current: Date, interval: Int, weekdays: [Int], calendar: Calendar) -> Date? {
        if weekdays.isEmpty {
            return calendar.date(byAdding: .weekOfYear, value: interval, to: current)
        }
        let wanted = Set(weekdays)
        // First matching weekday strictly after `current` (preserving the
        // time of day), then jump whole intervals forward so "every 2 weeks
        // on Mon/Wed" stays in its own weeks.
        var candidate = current
        for _ in 0..<14 {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: candidate) else { return nil }
            candidate = nextDay
            let weekday = calendar.component(.weekday, from: candidate)
            if wanted.contains(weekday) {
                if interval > 1, let shifted = calendar.date(byAdding: .weekOfYear, value: interval - 1, to: candidate) {
                    return shifted
                }
                return candidate
            }
        }
        return nil
    }
}

// MARK: - Snooze value types

public enum SnoozeUnit: String, Codable, Equatable, CaseIterable {
    case minutes, hours, days, weeks
    public var singular: String {
        switch self {
        case .minutes: return "minute"
        case .hours: return "hour"
        case .days: return "day"
        case .weeks: return "week"
        }
    }
    public var maximum: Int {
        switch self {
        case .minutes: return 366 * 24 * 60
        case .hours: return 366 * 24
        case .days: return 366
        case .weeks: return 52
        }
    }
}

/// A user-chosen snooze length. Semantics are deliberate across DST:
/// minutes and hours are *absolute* elapsed time; days and weeks are
/// *calendar* additions, so "1 day" keeps the same wall-clock time even
/// when a daylight-saving shift makes that span 23 or 25 hours long.
public struct SnoozeDuration: Equatable, Codable {
    public var amount: Int
    public var unit: SnoozeUnit

    public init(amount: Int, unit: SnoozeUnit) {
        self.amount = amount
        self.unit = unit
    }

    public var isValid: Bool {
        amount >= 1 && amount <= unit.maximum && approximateDays <= 366
    }
    public var approximateDays: Double {
        switch unit {
        case .minutes: return Double(amount) / (24 * 60)
        case .hours: return Double(amount) / 24
        case .days: return Double(amount)
        case .weeks: return Double(amount) * 7
        }
    }

    /// Absolute date this duration lands on, given an injected "now".
    public func date(from now: Date, calendar: Calendar) -> Date {
        switch unit {
        case .minutes:
            return now.addingTimeInterval(TimeInterval(amount * 60))
        case .hours:
            return now.addingTimeInterval(TimeInterval(amount * 3600))
        case .days:
            return calendar.date(byAdding: .day, value: amount, to: now) ?? now.addingTimeInterval(TimeInterval(amount * 86400))
        case .weeks:
            return calendar.date(byAdding: .day, value: amount * 7, to: now) ?? now.addingTimeInterval(TimeInterval(amount * 7 * 86400))
        }
    }

    public var summary: String { "\(amount) \(unit.singular)\(amount == 1 ? "" : "s")" }
}

/// Fixed snooze presets offered alongside custom durations.
public enum SnoozePreset: String, CaseIterable, Equatable {
    case fifteenMinutes, oneHour, tonight, tomorrow, nextWeek
    public var label: String {
        switch self {
        case .fifteenMinutes: return "15 minutes"
        case .oneHour: return "1 hour"
        case .tonight: return "Tonight"
        case .tomorrow: return "Tomorrow"
        case .nextWeek: return "Next week"
        }
    }
    public func date(from now: Date, calendar: Calendar) -> Date {
        switch self {
        case .fifteenMinutes:
            return SnoozeDuration(amount: 15, unit: .minutes).date(from: now, calendar: calendar)
        case .oneHour:
            return SnoozeDuration(amount: 1, unit: .hours).date(from: now, calendar: calendar)
        case .tonight:
            // Next 20:00 strictly after `now` (so "Tonight" late at night
            // means tomorrow evening, never a time already past).
            var candidate = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
            if candidate <= now {
                candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
            }
            return candidate
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400)
        case .nextWeek:
            return calendar.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400)
        }
    }
}

/// Parses short duration strings: "30m", "2h", "90m", "3d", "1w", "3 days".
/// Integers only in v1; "m" means minutes (there is no month unit);
/// anything zero, negative, fractional, unknown, or over ~1 year is rejected.
public func parseDuration(_ text: String) -> SnoozeDuration? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return nil }
    // Simple manual split: leading integer, then optional spaces + unit word.
    var digits = ""
    let scalars = Array(trimmed)
    var i = 0
    while i < scalars.count, scalars[i].isNumber { digits.append(scalars[i]); i += 1 }
    while i < scalars.count, scalars[i] == " " { i += 1 }
    let rest = String(scalars[i..<scalars.count])
    guard !digits.isEmpty, let amount = Int(digits), amount >= 1 else { return nil }
    let unit: SnoozeUnit
    switch rest {
    case "m", "min", "mins", "minute", "minutes": unit = .minutes
    case "h", "hr", "hrs", "hour", "hours": unit = .hours
    case "d", "day", "days": unit = .days
    case "w", "week", "weeks": unit = .weeks
    default: return nil
    }
    let duration = SnoozeDuration(amount: amount, unit: unit)
    return duration.isValid ? duration : nil
}

// MARK: - Location trigger (iOS-only enforcement; stored on all platforms)

public struct LocationTrigger: Codable, Equatable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var radiusMeters: Double
    /// true = notify on arrival, false = notify on departure.
    public var onEntry: Bool

    public init(name: String, latitude: Double, longitude: Double, radiusMeters: Double = 500, onEntry: Bool = true) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
        self.onEntry = onEntry
    }
}

// MARK: - Subtask / Reminder

public struct Subtask: Codable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool
    public init(id: UUID = UUID(), title: String, isCompleted: Bool = false) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
    }
}

public struct Reminder: Codable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var notes: String
    public var dueDate: Date?
    public var dueIsDateOnly: Bool
    public var recurrence: RecurrenceRule
    public var subtasks: [Subtask]
    public var flagged: Bool
    public var priority: Priority
    public var tags: [String]
    public var listId: UUID
    public var locationTrigger: LocationTrigger?
    public var completedAt: Date?
    /// When set and in the future, the reminder is snoozed: hidden from
    /// Today/Scheduled and notified at this date instead of `dueDate`.
    /// Snoozing never changes `dueDate`, so recurrence cadence is untouched.
    public var snoozedUntil: Date?
    /// Number of times a recurring reminder has rolled over on completion.
    public var completionCount: Int
    /// Timestamp of every completion (rollover or final) — drives streaks.
    public var completionHistory: [Date] = []
    /// Estimated length in minutes (timeline placement / planned-today
    /// total). nil = no estimate.
    public var estimatedMinutes: Int?
    /// Section (group header) within a list, if any.
    public var sectionId: UUID?
    /// Nag mode: repeat the notification every N minutes until completed.
    /// nil = off. Capped repeats are planned by NotificationPlanning.
    public var nagIntervalMinutes: Int?
    /// "My Day": pinned to today's curated focus list.
    public var isPinnedToday: Bool = false
    /// Attached photo/file references (files live beside the store).
    public var attachments: [AttachmentRef] = []
    /// Calendar event this reminder was manually linked/derived from, used
    /// to de-duplicate automatic calendar derivations.
    public var calendarEventId: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, notes: String = "", dueDate: Date? = nil,
                dueIsDateOnly: Bool = false, recurrence: RecurrenceRule = .none, subtasks: [Subtask] = [],
                flagged: Bool = false, priority: Priority = .none, tags: [String] = [], listId: UUID,
                locationTrigger: LocationTrigger? = nil, completedAt: Date? = nil, snoozedUntil: Date? = nil,
                completionCount: Int = 0, completionHistory: [Date] = [], estimatedMinutes: Int? = nil,
                sectionId: UUID? = nil, nagIntervalMinutes: Int? = nil, isPinnedToday: Bool = false,
                attachments: [AttachmentRef] = [],
                calendarEventId: String? = nil,
                createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.dueIsDateOnly = dueIsDateOnly
        self.recurrence = recurrence
        self.subtasks = subtasks
        self.flagged = flagged
        self.priority = priority
        self.tags = tags
        self.listId = listId
        self.locationTrigger = locationTrigger
        self.completedAt = completedAt
        self.snoozedUntil = snoozedUntil
        self.completionCount = completionCount
        self.completionHistory = completionHistory
        self.estimatedMinutes = estimatedMinutes
        self.sectionId = sectionId
        self.nagIntervalMinutes = nagIntervalMinutes
        self.isPinnedToday = isPinnedToday
        self.attachments = attachments
        self.calendarEventId = calendarEventId
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    public var isCompleted: Bool { completedAt != nil }

    /// True only while a snooze is still in the future at `now`; an expired
    /// snooze is ignored everywhere (the due date surfaces again).
    public func isSnoozed(at now: Date) -> Bool {
        guard let snoozedUntil else { return false }
        return snoozedUntil > now
    }

    /// The date notifications and due-grouping should use right now.
    public func effectiveDate(at now: Date) -> Date? {
        if isSnoozed(at: now), let snoozedUntil { return snoozedUntil }
        return dueDate
    }

    /// Snoozing replaces any previous snooze (from `now`, never stacked)
    /// and never touches `dueDate` or recurrence.
    public mutating func snooze(until date: Date, now: Date) {
        snoozedUntil = date
        updatedAt = now
    }
    public mutating func snooze(preset: SnoozePreset, now: Date, calendar: Calendar) {
        snooze(until: preset.date(from: now, calendar: calendar), now: now)
    }
    public mutating func snooze(duration: SnoozeDuration, now: Date, calendar: Calendar) {
        snooze(until: duration.date(from: now, calendar: calendar), now: now)
    }
    public mutating func unsnooze(now: Date) {
        snoozedUntil = nil
        updatedAt = now
    }

    /// Completes the reminder. For a recurring reminder the next due date is
    /// computed from the *original* `dueDate` (never from `snoozedUntil`),
    /// so snoozing cannot shift the cadence. Clarification rule: if that
    /// next occurrence is already at or before `now` — e.g. the reminder was
    /// snoozed past its next boundary — occurrences are skipped forward
    /// until the next due date is strictly after `now`, and
    /// `completionCount` still increments exactly once. Subtasks reset to
    /// incomplete on rollover. Completing always clears any snooze.
    public mutating func complete(now: Date, calendar: Calendar) {
        updatedAt = now
        snoozedUntil = nil
        completionHistory.append(now)
        guard recurrence.isRepeating, let due = dueDate else {
            completedAt = now
            return
        }
        var next = recurrence.nextDue(from: due, calendar: calendar)
        var hops = 0
        while let candidate = next, candidate <= now, hops < 1000 {
            next = recurrence.nextDue(from: candidate, calendar: calendar)
            hops += 1
        }
        completionCount += 1
        for index in subtasks.indices { subtasks[index].isCompleted = false }
        if let next {
            dueDate = next
            completedAt = nil
        } else {
            // Rule ended (end date passed) — the final occurrence completes.
            completedAt = now
        }
    }

    public mutating func markIncomplete(now: Date) {
        completedAt = nil
        snoozedUntil = nil
        updatedAt = now
    }
}

// MARK: - Lists

public enum SmartListKind: String, Codable, CaseIterable, Equatable {
    case today, scheduled, flagged, all, completed
    public var title: String {
        switch self {
        case .today: return "Today"
        case .scheduled: return "Scheduled"
        case .flagged: return "Flagged"
        case .all: return "All"
        case .completed: return "Completed"
        }
    }
    public var symbol: String {
        switch self {
        case .today: return "calendar.badge.clock"
        case .scheduled: return "calendar"
        case .flagged: return "flag.fill"
        case .all: return "tray.full"
        case .completed: return "checkmark.circle"
        }
    }
}

public struct ReminderList: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var colorName: String
    public var symbol: String
    public var isSmart: SmartListKind?
    public var isInbox: Bool
    public var sortOrder: Int
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, colorName: String = "blue", symbol: String = "list.bullet",
                isSmart: SmartListKind? = nil, isInbox: Bool = false, sortOrder: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.colorName = colorName
        self.symbol = symbol
        self.isSmart = isSmart
        self.isInbox = isInbox
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

/// A photo/file copied into the app container beside the store.
public struct AttachmentRef: Codable, Equatable, Identifiable {
    public var id: UUID
    /// Filename inside the store's Attachments/ directory.
    public var filename: String
    public var isImage: Bool
    public var createdAt: Date
    public init(id: UUID = UUID(), filename: String, isImage: Bool, createdAt: Date = Date()) {
        self.id = id
        self.filename = filename
        self.isImage = isImage
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey { case id, filename, isImage, createdAt }

    /// A stored filename must be a bare leaf name: no path separators and
    /// no parent-traversal, so a tampered store file cannot aim deletes
    /// or reads outside the Attachments/ directory.
    public static func isValidFilename(_ filename: String) -> Bool {
        guard !filename.isEmpty, filename != ".", filename != ".." else { return false }
        return !filename.contains("/") && !filename.contains("\\") && !filename.contains("..")
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let filename = try container.decode(String.self, forKey: .filename)
        guard AttachmentRef.isValidFilename(filename) else {
            throw DecodingError.dataCorruptedError(forKey: .filename, in: container,
                                                    debugDescription: "Unsafe attachment filename rejected")
        }
        id = try container.decode(UUID.self, forKey: .id)
        self.filename = filename
        isImage = try container.decode(Bool.self, forKey: .isImage)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

/// Collapsible group header inside a list (Things "headings" / Reminders sections).
public struct ReminderSection: Codable, Equatable, Identifiable {
    public var id: UUID
    public var listId: UUID
    public var name: String
    public var sortOrder: Int
    public init(id: UUID = UUID(), listId: UUID, name: String, sortOrder: Int = 0) {
        self.id = id
        self.listId = listId
        self.name = name
        self.sortOrder = sortOrder
    }
}

/// A saved reminder recipe (+ subtask titles) applied in one tap.
public struct ReminderTemplate: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var title: String
    public var notes: String
    public var subtaskTitles: [String]
    public var priority: Priority
    public var tags: [String]
    public var recurrence: RecurrenceRule
    public var estimatedMinutes: Int?
    public var isSeed: Bool
    public init(id: UUID = UUID(), name: String, title: String, notes: String = "", subtaskTitles: [String] = [],
                priority: Priority = .none, tags: [String] = [], recurrence: RecurrenceRule = .none,
                estimatedMinutes: Int? = nil, isSeed: Bool = false) {
        self.id = id
        self.name = name
        self.title = title
        self.notes = notes
        self.subtaskTitles = subtaskTitles
        self.priority = priority
        self.tags = tags
        self.recurrence = recurrence
        self.estimatedMinutes = estimatedMinutes
        self.isSeed = isSeed
    }
    public static func seedTemplates() -> [ReminderTemplate] {
        [
            ReminderTemplate(name: "Packing", title: "Pack for trip", subtaskTitles: ["Charger", "Documents", "Clothes for 3 days", "Toiletries", "Meds"], isSeed: true),
            ReminderTemplate(name: "Weekly review", title: "Weekly review", subtaskTitles: ["Clear inbox", "Review next week", "Check flagged items"], estimatedMinutes: 30, isSeed: true),
        ]
    }
}

/// User-defined smart list driven by the tiny query grammar in QueryLists.swift.
public struct UserSmartList: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var query: String
    public var sortOrder: Int
    public init(id: UUID = UUID(), name: String, query: String, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.query = query
        self.sortOrder = sortOrder
    }
}

public struct NudgeSettings: Codable, Equatable {
    /// Calendar-derived prep reminders. Default ON; derivation still only
    /// reads events after the user grants calendar permission in Settings.
    public var calendarDerivedEnabled: Bool = true
    // "Views & extras" toggles (owner expansion): every differentiator is
    // removable here without touching core lists/reminders. Defaults ON.
    public var matrixEnabled: Bool = true
    public var timelineEnabled: Bool = true
    public var myDayEnabled: Bool = true
    public var interactiveWidgetsEnabled: Bool = true
    public var focusTimerEnabled: Bool = true
    public var nagEnabled: Bool = true
    public var templatesEnabled: Bool = true
    public var attachmentsEnabled: Bool = true
    public var voiceEnabled: Bool = true
    public var streaksEnabled: Bool = true
    public var sectionsEnabled: Bool = true
    public init() {}
}

public struct NudgeData: Codable, Equatable {
    public var lists: [ReminderList]
    public var reminders: [Reminder]
    public var settings: NudgeSettings
    /// Event-id -> date until which that derivation stays hidden because the
    /// user completed/dismissed it (set to the event's end when completed).
    public var derivedSnoozes: [String: Date]
    public var sections: [ReminderSection] = []
    public var templates: [ReminderTemplate] = []
    public var queryLists: [UserSmartList] = []

    public init(lists: [ReminderList] = [], reminders: [Reminder] = [],
                settings: NudgeSettings = NudgeSettings(), derivedSnoozes: [String: Date] = [:],
                sections: [ReminderSection] = [], templates: [ReminderTemplate] = [],
                queryLists: [UserSmartList] = []) {
        self.lists = lists
        self.reminders = reminders
        self.settings = settings
        self.derivedSnoozes = derivedSnoozes
        self.sections = sections
        self.templates = templates.isEmpty ? ReminderTemplate.seedTemplates() : templates
        self.queryLists = queryLists
        ensureInbox()
    }

    public static let inboxListID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    public mutating func ensureInbox() {
        if !lists.contains(where: { $0.isInbox }) {
            lists.insert(ReminderList(id: Self.inboxListID, name: "Inbox", colorName: "gray",
                                      symbol: "tray", isInbox: true, sortOrder: -1,
                                      createdAt: Date(timeIntervalSince1970: 0)), at: 0)
        }
    }

    public var inboxList: ReminderList {
        lists.first(where: { $0.isInbox }) ?? ReminderList(id: Self.inboxListID, name: "Inbox", isInbox: true)
    }

    /// Deleting a custom list moves its reminders to Inbox (never deletes them).
    public mutating func deleteList(id: UUID) {
        guard let list = lists.first(where: { $0.id == id }), !list.isInbox, list.isSmart == nil else { return }
        let inboxID = inboxList.id
        for index in reminders.indices where reminders[index].listId == id {
            reminders[index].listId = inboxID
        }
        lists.removeAll { $0.id == id }
    }
}
