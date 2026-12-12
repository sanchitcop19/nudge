import Foundation

/// Platform-neutral snapshot of a calendar event (the EventKit layer maps
/// EKEvent -> this struct; everything below stays pure and testable).
public struct CalendarEventLite: Equatable {
    public var id: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var location: String
    public var notes: String
    public var isAllDay: Bool

    public init(id: String, title: String, startDate: Date, endDate: Date,
                location: String = "", notes: String = "", isAllDay: Bool = false) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.location = location
        self.notes = notes
        self.isAllDay = isAllDay
    }
}

public enum DerivedKind: String, Equatable {
    case eveningBefore = "evening-before"
    case flight
}

public struct DerivedReminder: Equatable, Identifiable {
    public var id: String { "\(kind.rawValue)-\(eventId)" }
    public var eventId: String
    public var title: String
    public var body: String
    public var fireDate: Date
    public var eventStart: Date
    public var kind: DerivedKind
}

/// Pure derivation rules for automatic "prep" reminders projected from the
/// user's calendar. Derived items are never stored copies: they are
/// recomputed from live events on launch/foreground, so deleting or moving
/// a calendar event removes/moves its derivation with no cleanup bookkeeping.
///
/// Rules (documented, deterministic):
/// 1. Flight: title/location/notes mention a flight (flight/boarding/✈,
///    "Airport", or an airport code before "Airport") -> remind 3 hours
///    before the event start. Skipped if that fire time is already past.
/// 2. Evening-before: an event *tomorrow* with a non-empty location or a
///    travel keyword (trip/travel/conference/visit) -> remind today at
///    20:00 to prepare. Skipped if 20:00 today is already past.
/// Window: only events starting from `now` up to 14 days ahead.
/// Suppressors: events already linked from a manual reminder, and events
/// whose derived entry the user completed (`snoozedUntilByEvent[id]` in the
/// future) — completing a derivation hides it until that date.
public enum EventKitDerivation {
    public static let windowDays = 14

    private static let travelKeywords = ["trip", "travel", "conference", "visit", "flight", "retreat", "offsite"]

    public static func derive(events: [CalendarEventLite], now: Date, calendar: Calendar,
                              manualEventIds: Set<String> = [],
                              snoozedUntilByEvent: [String: Date] = [:]) -> [DerivedReminder] {
        let windowEnd = calendar.date(byAdding: .day, value: windowDays, to: now) ?? now
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now

        var output: [DerivedReminder] = []
        for event in events {
            guard event.startDate >= now, event.startDate <= windowEnd else { continue }
            guard !manualEventIds.contains(event.id) else { continue }
            if let until = snoozedUntilByEvent[event.id], until > now { continue }

            if isFlight(event) {
                let fire = event.startDate.addingTimeInterval(-3 * 3600)
                if fire > now {
                    output.append(DerivedReminder(
                        eventId: event.id,
                        title: "Flight prep: \(event.title)",
                        body: "Your flight \(event.title) starts soon — check in and head to the airport.",
                        fireDate: fire,
                        eventStart: event.startDate,
                        kind: .flight))
                }
                continue // flight rule wins; never double-derive evening-before
            }

            let eventDay = calendar.startOfDay(for: event.startDate)
            guard eventDay == tomorrowStart else { continue }
            let hasLocation = !event.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let haystack = (event.title + " " + event.notes).lowercased()
            let hasTravel = travelKeywords.contains { haystack.contains($0) }
            guard hasLocation || hasTravel else { continue }

            guard let fire = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now), fire > now else { continue }
            let whereText = hasLocation ? " at \(event.location)" : ""
            output.append(DerivedReminder(
                eventId: event.id,
                title: "Prepare for \(event.title)",
                body: "\(event.title) is tomorrow\(whereText). Get everything ready tonight.",
                fireDate: fire,
                eventStart: event.startDate,
                kind: .eveningBefore))
        }
        return output.sorted { $0.fireDate < $1.fireDate }
    }

    public static func isFlight(_ event: CalendarEventLite) -> Bool {
        let haystack = "\(event.title) \(event.location) \(event.notes)"
        let lower = haystack.lowercased()
        if lower.contains("flight") || lower.contains("boarding") || haystack.contains("✈") { return true }
        if lower.contains("airport") { return true }
        return false
    }
}
