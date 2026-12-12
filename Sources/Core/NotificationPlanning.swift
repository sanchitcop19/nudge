import Foundation

/// One notification the app should have scheduled. Pure value: the platform
/// applier turns these into UNUserNotificationRequests.
public struct PlannedNotification: Equatable, Identifiable {
    public var id: String
    public var title: String
    public var body: String
    /// nil for location-triggered requests.
    public var fireDate: Date?
    public var reminderId: UUID?
    /// Region identifier (matches the LocationTrigger's stable id) when
    /// this is a location request.
    public var regionIdentifier: String?
    public var notifyOnEntry: Bool = true
    public var latitude: Double?
    public var longitude: Double?
    public var radiusMeters: Double?

    public init(id: String, title: String, body: String, fireDate: Date? = nil,
                reminderId: UUID? = nil, regionIdentifier: String? = nil, notifyOnEntry: Bool = true,
                latitude: Double? = nil, longitude: Double? = nil, radiusMeters: Double? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.fireDate = fireDate
        self.reminderId = reminderId
        self.regionIdentifier = regionIdentifier
        self.notifyOnEntry = notifyOnEntry
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }
}

/// Pure notification planning: given the full reminder set (+ calendar
/// derivations) and an injected `now`, decide exactly which requests should
/// exist. Re-planning on every mutation makes rules simple and testable:
/// - completed reminders plan nothing (their identifier is cancelled by the
///   applier because it is absent from the new plan);
/// - a future snooze replaces the due notification — the original due
///   notification is NOT planned while snoozed, only one at `snoozedUntil`;
///   completing or unsnoozing re-plans from the normal due date;
/// - recurring reminders also plan their next occurrence;
/// - past due dates plan nothing (overdue items surface in Today instead of
///   firing a stale notification);
/// - location triggers plan a region request (iOS enforcement only).
public enum NotificationPlanning {
    public static let identifierPrefix = "nudge-"

    public static let maxNagRepeats = 10

    public static func plan(reminders: [Reminder], now: Date, calendar: Calendar,
                            derived: [DerivedReminder] = [], nagMasterEnabled: Bool = true) -> [PlannedNotification] {
        var planned: [PlannedNotification] = []
        for reminder in reminders where !reminder.isCompleted {
            let snoozed = reminder.isSnoozed(at: now)
            if let effective = reminder.effectiveDate(at: now), effective > now {
                let suffix = snoozed ? "snooze" : "due"
                planned.append(PlannedNotification(
                    id: "\(identifierPrefix)\(reminder.id.uuidString)-\(suffix)",
                    title: reminder.title,
                    body: bodyText(for: reminder, snoozed: snoozed),
                    fireDate: effective,
                    reminderId: reminder.id))
            }
            if !snoozed, reminder.recurrence.isRepeating, let due = reminder.dueDate,
               let next = reminder.recurrence.nextDue(from: due, calendar: calendar), next > now {
                planned.append(PlannedNotification(
                    id: "\(identifierPrefix)\(reminder.id.uuidString)-next",
                    title: reminder.title,
                    body: bodyText(for: reminder, snoozed: false),
                    fireDate: next,
                    reminderId: reminder.id))
            }
            // Nag mode (Due/Alarmed-style): repeat every N minutes after the
            // effective fire date, up to maxNagRepeats, until the reminder
            // is completed (completed reminders plan nothing, so nags stop)
            // or snoozed/completed changes re-plan the set.
            if nagMasterEnabled, let interval = reminder.nagIntervalMinutes, interval >= 1,
               let effective = reminder.effectiveDate(at: now), effective > now {
                for repeatIndex in 1...maxNagRepeats {
                    let fire = effective.addingTimeInterval(TimeInterval(repeatIndex * interval * 60))
                    planned.append(PlannedNotification(
                        id: "\(identifierPrefix)\(reminder.id.uuidString)-nag-\(repeatIndex)",
                        title: reminder.title,
                        body: "Still due — nagging until you mark it done.",
                        fireDate: fire,
                        reminderId: reminder.id))
                }
            }
            if let trigger = reminder.locationTrigger {
                planned.append(PlannedNotification(
                    id: "\(identifierPrefix)\(reminder.id.uuidString)-place",
                    title: reminder.title,
                    body: trigger.onEntry ? "You've arrived at \(trigger.name)" : "You've left \(trigger.name)",
                    fireDate: nil,
                    reminderId: reminder.id,
                    regionIdentifier: "nudge-place-\(reminder.id.uuidString)",
                    notifyOnEntry: trigger.onEntry,
                    latitude: trigger.latitude, longitude: trigger.longitude,
                    radiusMeters: trigger.radiusMeters))
            }
        }
        for item in derived where item.fireDate > now {
            planned.append(PlannedNotification(
                id: "\(identifierPrefix)derived-\(item.id)",
                title: item.title,
                body: item.body,
                fireDate: item.fireDate,
                reminderId: nil))
        }
        return planned.sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }
    }

    private static func bodyText(for reminder: Reminder, snoozed: Bool) -> String {
        if snoozed { return "Snoozed reminder" }
        if !reminder.notes.isEmpty { return reminder.notes }
        if reminder.flagged { return "Flagged" }
        return "Reminder"
    }
}
