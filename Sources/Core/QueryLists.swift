import Foundation

/// Tiny smart-filter query language for user-defined smart lists.
/// Grammar (space-separated terms, ANDed together):
///   today            due today or overdue (snoozed-future hidden)
///   overdue          due before today
///   flagged
///   p1 | p2 | p3     priority high | medium | low   (p1 = highest, Todoist-style)
///   #tag  or  tag:tag
///   list:Name        reminders in the list with that name (case-insensitive)
///   next 7 days      due within the next N days including today (also `next7days`? no — three tokens, or `next7d`)
///   nodate           no due date
///   anything else    case-insensitive keyword match on title/notes/tags
/// Examples: `today p1`, `#work next 7 days`, `overdue flagged`, `list:Errands`
public enum QueryTerm: Equatable {
    case today, overdue, flagged, noDate
    case priority(Priority)
    case tag(String)
    case listName(String)
    case nextDays(Int)
    case keyword(String)
}

public enum QueryLists {
    public static func parse(_ query: String) -> [QueryTerm] {
        let tokens = query.split(separator: " ").map(String.init)
        var terms: [QueryTerm] = []
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            let lower = token.lowercased()
            // "next 7 days" (three tokens)
            if lower == "next", i + 2 < tokens.count,
               let days = Int(tokens[i + 1]),
               tokens[i + 2].lowercased().hasPrefix("day") {
                terms.append(.nextDays(days))
                i += 3
                continue
            }
            switch lower {
            case "today": terms.append(.today)
            case "overdue": terms.append(.overdue)
            case "flagged": terms.append(.flagged)
            case "nodate", "no-date": terms.append(.noDate)
            case "p1": terms.append(.priority(.high))
            case "p2": terms.append(.priority(.medium))
            case "p3": terms.append(.priority(.low))
            default:
                if token.hasPrefix("#"), token.count > 1 {
                    terms.append(.tag(String(token.dropFirst())))
                } else if lower.hasPrefix("tag:") {
                    terms.append(.tag(String(token.dropFirst(4))))
                } else if lower.hasPrefix("list:") {
                    terms.append(.listName(String(token.dropFirst(5))))
                } else if lower.hasPrefix("next"), lower.hasSuffix("d"),
                          let days = Int(lower.dropFirst(4).dropLast()), days >= 0 {
                    terms.append(.nextDays(days))
                } else {
                    terms.append(.keyword(token))
                }
            }
            i += 1
        }
        return terms
    }

    public static func evaluate(_ query: String, reminders: [Reminder], lists: [ReminderList],
                                now: Date, calendar: Calendar) -> [Reminder] {
        evaluate(terms: parse(query), reminders: reminders, lists: lists, now: now, calendar: calendar)
    }

    public static func evaluate(terms: [QueryTerm], reminders: [Reminder], lists: [ReminderList],
                                now: Date, calendar: Calendar) -> [Reminder] {
        let startToday = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: startToday) ?? now
        let listNameByID = Dictionary(uniqueKeysWithValues: lists.map { ($0.id.uuidString, $0.name.lowercased()) })

        func matches(_ reminder: Reminder, term: QueryTerm) -> Bool {
            let snoozed = reminder.isSnoozed(at: now)
            switch term {
            case .today:
                guard !snoozed, let due = reminder.dueDate else { return false }
                return due < tomorrow
            case .overdue:
                guard !snoozed, let due = reminder.dueDate else { return false }
                return due < startToday
            case .flagged:
                return reminder.flagged
            case .noDate:
                return reminder.dueDate == nil
            case .priority(let priority):
                return reminder.priority == priority
            case .tag(let tag):
                return reminder.tags.contains { $0.lowercased() == tag.lowercased() }
            case .listName(let name):
                return listNameByID[reminder.listId.uuidString] == name.lowercased()
            case .nextDays(let days):
                guard !snoozed, let due = reminder.dueDate else { return false }
                let end = calendar.date(byAdding: .day, value: max(0, days) + 1, to: startToday) ?? tomorrow
                return due >= startToday && due < end
            case .keyword(let word):
                let needle = word.lowercased()
                return reminder.title.lowercased().contains(needle)
                    || reminder.notes.lowercased().contains(needle)
                    || reminder.tags.contains { $0.lowercased().contains(needle) }
            }
        }

        return SmartLists.sortByDue(reminders.filter { reminder in
            guard !reminder.isCompleted else { return false }
            return terms.allSatisfy { matches(reminder, term: $0) }
        })
    }
}
