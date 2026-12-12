import Foundation

/// Pure core behind the interactive widget buttons. The widget AppIntents
/// (which must live in the widget extension) call these on the shared
/// store data, save, and re-plan — completing/snoozing from the widget
/// therefore uses exactly the same recurrence/snooze semantics as the app.
public enum WidgetActions {
    @discardableResult
    public static func completeReminder(id: UUID, in data: inout NudgeData, now: Date, calendar: Calendar) -> Bool {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return false }
        data.reminders[index].complete(now: now, calendar: calendar)
        return true
    }

    @discardableResult
    public static func snoozeReminder(id: UUID, preset: SnoozePreset, in data: inout NudgeData, now: Date, calendar: Calendar) -> Bool {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return false }
        data.reminders[index].snooze(preset: preset, now: now, calendar: calendar)
        return true
    }

    @discardableResult
    public static func snoozeReminder(id: UUID, duration: SnoozeDuration, in data: inout NudgeData, now: Date, calendar: Calendar) -> Bool {
        guard duration.isValid, let index = data.reminders.firstIndex(where: { $0.id == id }) else { return false }
        data.reminders[index].snooze(duration: duration, now: now, calendar: calendar)
        return true
    }
}
