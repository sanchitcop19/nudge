import AppIntents
import Foundation

/// Siri / Shortcuts capture: "Add reminder in Nudge" with free text such as
/// "Call mom tomorrow 9am". The text goes through the same pure NL parser
/// as quick-add, the reminder is saved straight to the local store, and
/// notifications are re-planned — no confirmation screen in the app.
@available(iOS 17.0, *)
struct AddReminderIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Reminder"
    static var description = IntentDescription("Add a reminder to Nudge. Try \u{201C}Call mom tomorrow 9am\u{201D}.")

    @Parameter(title: "Reminder")
    var reminderTitle: String

    @Parameter(title: "Details", default: "")
    var details: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = ([reminderTitle, details].joined(separator: " ")).trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = CapturePolicy.cappedParsed(NLParser.parse(text, now: Date(), calendar: Calendar.current))
        guard !parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .result(dialog: "I couldn't turn that into a reminder — try a title with a date like \u{201C}Call mom tomorrow 9am\u{201D}.")
        }
        let fileStore = NudgeFileStore()
        var data = NudgeData()
        var alreadyThere = false
        let captureNow = Date()
        // Whole load-drain-append-save inside the cross-process store lock.
        // Repeat submissions (same title+due inside the dedupe window)
        // are skipped instead of stacking duplicates.
        fileStore.withLock {
            data = fileStore.load()
            data.ensureInbox()
            for pending in InboxStore.drain(directory: fileStore.directory)
            where !pending.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let capped = CapturePolicy.cappedParsed(pending)
                guard !CapturePolicy.isDuplicate(title: capped.title, dueDate: capped.dueDate, in: data.reminders, now: captureNow) else { continue }
                data.reminders.append(Reminder(title: capped.title, notes: capped.notes, dueDate: capped.dueDate,
                                               dueIsDateOnly: capped.dueIsDateOnly, recurrence: capped.recurrence,
                                               flagged: capped.flagged, priority: capped.priority, tags: capped.tags,
                                               listId: data.inboxList.id, createdAt: captureNow))
            }
            alreadyThere = CapturePolicy.isDuplicate(title: parsed.title, dueDate: parsed.dueDate, in: data.reminders, now: captureNow)
            if !alreadyThere {
                data.reminders.append(Reminder(title: parsed.title, notes: parsed.notes, dueDate: parsed.dueDate,
                                               dueIsDateOnly: parsed.dueIsDateOnly, recurrence: parsed.recurrence,
                                               flagged: parsed.flagged, priority: parsed.priority, tags: parsed.tags,
                                               listId: data.inboxList.id, createdAt: captureNow))
            }
            _ = fileStore.save(data)
        }
        let planned = NotificationPlanning.plan(reminders: data.reminders, now: Date(), calendar: Calendar.current)
        await NotificationApplier.shared.sync(planned: planned)
        if alreadyThere {
            return .result(dialog: "That reminder is already in Nudge.")
        }
        return .result(dialog: "Added \u{201C}\(parsed.title)\u{201D} to Nudge.")
    }
}

@available(iOS 17.0, *)
struct NudgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddReminderIntent(), phrases: [
            "Add reminder in \(.applicationName)",
            "New reminder in \(.applicationName)",
            "Remind me in \(.applicationName)",
        ])
    }
}
