import Foundation

public enum ReminderSort: String, CaseIterable, Equatable {
    case dueDate, priority, title, created
    public var label: String {
        switch self {
        case .dueDate: return "Due date"
        case .priority: return "Priority"
        case .title: return "Title"
        case .created: return "Date added"
        }
    }
}

/// Pure filtering/sorting for smart lists and search. Every rule takes an
/// injected `now` + `calendar` so timezones and DST are testable without the
/// wall clock.
///
/// Snooze rule (owner-defined): while `snoozedUntil` is in the future the
/// reminder is hidden from Today (including overdue counts) and from
/// Scheduled, but remains visible in All / Flagged / its list with a
/// "Snoozed until …" caption. Once the snooze instant passes, the original
/// due date surfaces again automatically.
public enum SmartLists {
    public static func filter(_ kind: SmartListKind, reminders: [Reminder], now: Date, calendar: Calendar) -> [Reminder] {
        let visible = reminders.filter { !$0.isSnoozed(at: now) }
        switch kind {
        case .today:
            let start = calendar.startOfDay(for: now)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? now
            return sortByDue(visible.filter { reminder in
                guard !reminder.isCompleted, let due = reminder.dueDate else { return false }
                return due < tomorrow // today plus everything overdue
            })
        case .scheduled:
            return sortByDue(visible.filter { !$0.isCompleted && $0.dueDate != nil })
        case .flagged:
            return sortByDue(reminders.filter { !$0.isCompleted && $0.flagged })
        case .all:
            return sortByDue(reminders.filter { !$0.isCompleted })
        case .completed:
            return reminders
                .filter { $0.isCompleted }
                .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        }
    }

    public static func reminders(inList listId: UUID, reminders: [Reminder], now: Date) -> [Reminder] {
        sortByDue(reminders.filter { !$0.isCompleted && $0.listId == listId })
    }

    public static func search(_ query: String, in reminders: [Reminder]) -> [Reminder] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return reminders.filter { reminder in
            if reminder.title.lowercased().contains(q) { return true }
            if reminder.notes.lowercased().contains(q) { return true }
            if reminder.tags.contains(where: { $0.lowercased().contains(q) }) { return true }
            if reminder.subtasks.contains(where: { $0.title.lowercased().contains(q) }) { return true }
            return false
        }
    }

    public static func sorted(_ reminders: [Reminder], by sort: ReminderSort) -> [Reminder] {
        switch sort {
        case .dueDate: return sortByDue(reminders)
        case .title: return reminders.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .created: return reminders.sorted { $0.createdAt < $1.createdAt }
        case .priority: return reminders.sorted {
            let a = priorityRank($0.priority), b = priorityRank($1.priority)
            if a != b { return a > b }
            return ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
        }
        }
    }

    private static func priorityRank(_ p: Priority) -> Int {
        switch p {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        case .none: return 0
        }
    }

    public static func sortByDue(_ reminders: [Reminder]) -> [Reminder] {
        reminders.sorted {
            let a = $0.dueDate ?? .distantFuture
            let b = $1.dueDate ?? .distantFuture
            if a != b { return a < b }
            if $0.priority != $1.priority { return priorityRank($0.priority) > priorityRank($1.priority) }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }
}
