import Foundation

// MARK: - Eisenhower matrix

public enum MatrixQuadrant: String, CaseIterable, Equatable {
    case doNow, schedule, delegate, delete
    public var title: String {
        switch self {
        case .doNow: return "Do"
        case .schedule: return "Schedule"
        case .delegate: return "Delegate"
        case .delete: return "Delete"
        }
    }
    public var subtitle: String {
        switch self {
        case .doNow: return "Urgent + important"
        case .schedule: return "Important, not urgent"
        case .delegate: return "Urgent, not important"
        case .delete: return "Neither — drop or defer"
        }
    }
}

/// Quadrant rules (documented and test-pinned): importance = high priority
/// or flagged; urgency = due today/tomorrow or overdue. Snoozed-future and
/// completed reminders are excluded by `classify`.
public enum EisenhowerMatrix {
    public static func quadrant(for reminder: Reminder, now: Date, calendar: Calendar) -> MatrixQuadrant {
        let important = reminder.priority == .high || reminder.flagged
        let startToday = calendar.startOfDay(for: now)
        let urgentHorizon = calendar.date(byAdding: .day, value: 2, to: startToday) ?? now
        let urgent = reminder.dueDate.map { $0 < urgentHorizon } ?? false
        switch (important, urgent) {
        case (true, true): return .doNow
        case (true, false): return .schedule
        case (false, true): return .delegate
        case (false, false): return .delete
        }
    }

    public static func classify(_ reminders: [Reminder], now: Date, calendar: Calendar) -> [MatrixQuadrant: [Reminder]] {
        var grouped: [MatrixQuadrant: [Reminder]] = Dictionary(uniqueKeysWithValues: MatrixQuadrant.allCases.map { ($0, []) })
        for reminder in reminders where !reminder.isCompleted && !reminder.isSnoozed(at: now) {
            grouped[quadrant(for: reminder, now: now, calendar: calendar), default: []].append(reminder)
        }
        for key in grouped.keys {
            grouped[key] = SmartLists.sortByDue(grouped[key] ?? [])
        }
        return grouped
    }
}

// MARK: - Day timeline placement

public struct TimelineSlot: Equatable {
    public var start: Date
    public var end: Date
    public var title: String
    /// nil estimate = 30-minute display default (never persisted).
    public var estimatedMinutes: Int
    public var reminderId: UUID?
    public var isCalendarEvent: Bool = false
    public var overlaps: Bool = false

    public init(start: Date, end: Date, title: String, estimatedMinutes: Int, reminderId: UUID? = nil, isCalendarEvent: Bool = false) {
        self.start = start
        self.end = end
        self.title = title
        self.estimatedMinutes = estimatedMinutes
        self.reminderId = reminderId
        self.isCalendarEvent = isCalendarEvent
    }
}

public enum DayTimeline {
    public static let defaultEstimateMinutes = 30

    /// Builds slots for one day from reminders due that day + calendar
    /// events, sorted by start, with overlap flags set (a slot overlaps
    /// when it starts before the previous slot ends).
    public static func slots(reminders: [Reminder], events: [CalendarEventLite],
                             day: Date, calendar: Calendar) -> [TimelineSlot] {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        var result: [TimelineSlot] = []
        for reminder in reminders where !reminder.isCompleted {
            guard let due = reminder.dueDate, due >= dayStart, due < dayEnd else { continue }
            let minutes = reminder.estimatedMinutes ?? defaultEstimateMinutes
            result.append(TimelineSlot(start: due,
                                       end: due.addingTimeInterval(TimeInterval(minutes * 60)),
                                       title: reminder.title,
                                       estimatedMinutes: minutes,
                                       reminderId: reminder.id))
        }
        for event in events where event.startDate >= dayStart && event.startDate < dayEnd {
            result.append(TimelineSlot(start: event.startDate, end: event.endDate,
                                       title: event.title,
                                       estimatedMinutes: max(1, Int(event.endDate.timeIntervalSince(event.startDate) / 60)),
                                       reminderId: nil, isCalendarEvent: true))
        }
        result.sort { $0.start < $1.start }
        for index in result.indices where index > 0 {
            if result[index].start < result[index - 1].end {
                result[index].overlaps = true
                result[index - 1].overlaps = true
            }
        }
        return result
    }

    public static func totalPlannedMinutes(reminders: [Reminder], day: Date, calendar: Calendar) -> Int {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        return reminders
            .filter { !$0.isCompleted && $0.dueDate.map { $0 >= dayStart && $0 < dayEnd } ?? false }
            .reduce(0) { $0 + ($1.estimatedMinutes ?? defaultEstimateMinutes) }
    }

    /// First gap of `durationMinutes` inside [dayStart, dayEnd) that fits
    /// between occupied ranges; nil when the day cannot fit it. Occupied
    /// ranges may be unsorted — they are sorted here.
    public static func firstFit(durationMinutes: Int, occupied: [(Date, Date)],
                                dayStart: Date, dayEnd: Date) -> Date? {
        let duration = TimeInterval(max(1, durationMinutes) * 60)
        var cursor = dayStart
        for (start, end) in occupied.sorted(by: { $0.0 < $1.0 }) {
            if start > cursor && start.timeIntervalSince(cursor) >= duration {
                return cursor
            }
            cursor = max(cursor, end)
        }
        return cursor.addingTimeInterval(duration) <= dayEnd ? cursor : nil
    }
}

// MARK: - Recurrence streaks

/// Day-based streaks over `completionHistory` (Habitify-style dots). The
/// streak counts consecutive days with ≥1 completion ending today — or
/// yesterday, so an in-progress day doesn't read as broken yet. Weekly or
/// sparser recurrences therefore streak on their completion days; the dots
/// view shows the last 7 calendar days either way.
public enum RecurrenceStreaks {
    public static func daysWithCompletions(_ history: [Date], calendar: Calendar) -> Set<Date> {
        Set(history.map { calendar.startOfDay(for: $0) })
    }

    public static func currentStreak(history: [Date], now: Date, calendar: Calendar) -> Int {
        let days = daysWithCompletions(history, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        var cursor: Date?
        if days.contains(today) {
            cursor = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), days.contains(yesterday) {
            cursor = yesterday
        }
        guard var day = cursor else { return 0 }
        var streak = 0
        while days.contains(day) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    /// Seven booleans, oldest → today: was there a completion that day?
    public static func lastSevenDots(history: [Date], now: Date, calendar: Calendar) -> [Bool] {
        let days = daysWithCompletions(history, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        return (0..<7).map { offset in
            guard let day = calendar.date(byAdding: .day, value: offset - 6, to: today) else { return false }
            return days.contains(day)
        }
    }
}

// MARK: - Templates

public enum TemplateApplication {
    /// Applies a template as a fresh reminder: subtasks reset to
    /// incomplete, no snooze/completion state is carried over, and no due
    /// date is invented (applying sets the template's recurrence summary
    /// only when the template carries a repeating rule — due date stays
    /// whatever the caller picks in the editor).
    public static func makeReminder(from template: ReminderTemplate, listId: UUID, now: Date) -> Reminder {
        Reminder(title: template.title, notes: template.notes,
                 recurrence: template.recurrence,
                 subtasks: template.subtaskTitles.map { Subtask(title: $0) },
                 priority: template.priority, tags: template.tags, listId: listId,
                 estimatedMinutes: template.estimatedMinutes, createdAt: now)
    }

    public static func template(from reminder: Reminder, name: String) -> ReminderTemplate {
        ReminderTemplate(name: name, title: reminder.title, notes: reminder.notes,
                         subtaskTitles: reminder.subtasks.map(\.title),
                         priority: reminder.priority, tags: reminder.tags,
                         recurrence: reminder.recurrence,
                         estimatedMinutes: reminder.estimatedMinutes)
    }
}
