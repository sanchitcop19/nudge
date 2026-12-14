import Foundation
#if os(iOS)
import UIKit
#endif

/// Observable app state: owns `NudgeData`, persists it through
/// `NudgeFileStore` on every mutation, re-plans notifications, drains the
/// share-extension inbox, and refreshes calendar derivations on
/// launch/foreground. Derived calendar items are projections, never stored.
@MainActor
public final class ReminderStore: ObservableObject {
    @Published public private(set) var data: NudgeData
    @Published public private(set) var derived: [DerivedReminder] = []
    /// Latest calendar snapshot (timeline blocks); refreshed alongside
    /// derivations, empty without calendar permission.
    @Published public private(set) var calendarEvents: [CalendarEventLite] = []
    /// Row currently selected (macOS keyboard snooze + context menus set it).
    @Published public var selectedReminderID: UUID?
    /// Set by row context menus / Cmd+Shift+S to ask the visible list to
    /// present the custom snooze sheet for this reminder.
    @Published public var pendingCustomSnoozeID: UUID?

    public let fileStore: NudgeFileStore
    public let calendarService = CalendarService()

    public var lastLoadOutcome: NudgeFileStore.LoadOutcome { fileStore.lastLoadOutcome }

    public init(fileStore: NudgeFileStore = NudgeFileStore()) {
        self.fileStore = fileStore
        var loaded = fileStore.load()
        loaded.ensureInbox()
        self.data = loaded
        let wasMissing = fileStore.lastLoadOutcome == .missing
        fileStore.withLock {
            _ = drainInboxIntoData(&loaded)
        }
        self.data = loaded
        if wasMissing {
            _ = fileStore.save(loaded)
        }
        rescheduleNotifications()
    }

    // MARK: Persistence / side effects

    public func saveAndReplan() {
        _ = fileStore.save(data)
        rescheduleNotifications()
    }

    public func rescheduleNotifications() {
        let planned = NotificationPlanning.plan(reminders: data.reminders, now: Date(),
                                                calendar: Calendar.current, derived: derived,
                                                nagMasterEnabled: data.settings.nagEnabled)
        Task { await NotificationApplier.shared.sync(planned: planned) }
    }

    /// Re-read disk (another process — App Intent / share drain — may have
    /// saved), drain the shared inbox, refresh derivations. Call on
    /// launch and every foreground.
    public func reloadFromDiskAndRefresh() {
        var loaded = NudgeData()
        // Load-drain-save as one locked transaction against the other
        // processes (widget/Siri/share) sharing this store file.
        fileStore.withLock {
            loaded = fileStore.load()
            loaded.ensureInbox()
            if drainInboxIntoData(&loaded) { _ = fileStore.save(loaded) }
        }
        data = loaded
        refreshDerivedFromCalendar()
        rescheduleNotifications()
    }

    @discardableResult
    private func drainInboxIntoData(_ data: inout NudgeData) -> Bool {
        let pending = InboxStore.drain(directory: fileStore.directory)
        guard !pending.isEmpty else { return false }
        for parsed in pending where !parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let capped = CapturePolicy.cappedParsed(parsed)
            let now = Date()
            guard !CapturePolicy.isDuplicate(title: capped.title, dueDate: capped.dueDate, in: data.reminders, now: now) else { continue }
            data.reminders.append(makeReminder(from: capped, listId: data.inboxList.id, now: now))
        }
        return true
    }

    public func refreshDerivedFromCalendar() {
        guard data.settings.calendarDerivedEnabled else {
            derived = []
            return
        }
        calendarService.refreshAuthorization()
        let now = Date()
        let events = calendarService.fetchUpcoming(now: now)
        calendarEvents = events
        let manualIDs = Set(data.reminders.compactMap(\.calendarEventId))
        derived = EventKitDerivation.derive(events: events, now: now, calendar: Calendar.current,
                                            manualEventIds: manualIDs,
                                            snoozedUntilByEvent: data.derivedSnoozes)
    }

    /// Completing a derived prep item hides that derivation until the event
    /// starts (stored locally by event id) — it does not delete anything.
    public func completeDerived(_ item: DerivedReminder) {
        data.derivedSnoozes[item.eventId] = item.eventStart
        derived.removeAll { $0.id == item.id }
        saveAndReplan()
    }

    // MARK: Reminders

    public func makeReminder(from parsed: ParsedReminder, listId: UUID, now: Date) -> Reminder {
        let capped = CapturePolicy.cappedParsed(parsed)
        return Reminder(title: capped.title, notes: capped.notes, dueDate: capped.dueDate,
                        dueIsDateOnly: capped.dueIsDateOnly, recurrence: capped.recurrence,
                        flagged: capped.flagged, priority: capped.priority, tags: capped.tags,
                        listId: listId, createdAt: now)
    }

    @discardableResult
    public func addParsed(_ parsed: ParsedReminder, listId: UUID, now: Date = Date(), dedupe: Bool = false) -> Reminder? {
        let title = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        // Repeat-submission guard for external capture paths (share/Siri/
        // URL): same title+due already captured within the dedupe window
        // is skipped. In-app quick-add passes dedupe: false by default.
        if dedupe, CapturePolicy.isDuplicate(title: title, dueDate: parsed.dueDate, in: data.reminders, now: now) {
            return nil
        }
        let reminder = makeReminder(from: parsed, listId: listId, now: now)
        data.reminders.append(reminder)
        saveAndReplan()
        return reminder
    }

    public func upsert(_ reminder: Reminder) {
        if let index = data.reminders.firstIndex(where: { $0.id == reminder.id }) {
            data.reminders[index] = reminder
        } else {
            data.reminders.append(reminder)
        }
        saveAndReplan()
    }

    public func deleteReminder(id: UUID) {
        if let reminder = data.reminders.first(where: { $0.id == id }) {
            AttachmentStore.deleteFiles(for: reminder, directory: fileStore.directory)
        }
        data.reminders.removeAll { $0.id == id }
        if selectedReminderID == id { selectedReminderID = nil }
        saveAndReplan()
    }

    public func toggleComplete(id: UUID) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        if data.reminders[index].isCompleted {
            data.reminders[index].markIncomplete(now: Date())
        } else {
            data.reminders[index].complete(now: Date(), calendar: Calendar.current)
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
        }
        saveAndReplan()
    }

    public func toggleFlag(id: UUID) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].flagged.toggle()
        data.reminders[index].updatedAt = Date()
        saveAndReplan()
    }

    public func toggleSubtask(reminderId: UUID, subtaskId: UUID) {
        guard let r = data.reminders.firstIndex(where: { $0.id == reminderId }),
              let s = data.reminders[r].subtasks.firstIndex(where: { $0.id == subtaskId }) else { return }
        data.reminders[r].subtasks[s].isCompleted.toggle()
        data.reminders[r].updatedAt = Date()
        saveAndReplan()
    }

    // MARK: Snooze (presets + custom durations share these entry points)

    public func snooze(id: UUID, preset: SnoozePreset, now: Date = Date()) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].snooze(preset: preset, now: now, calendar: Calendar.current)
        saveAndReplan()
    }

    public func snooze(id: UUID, duration: SnoozeDuration, now: Date = Date()) {
        guard duration.isValid,
              let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].snooze(duration: duration, now: now, calendar: Calendar.current)
        saveAndReplan()
    }

    public func snooze(id: UUID, until date: Date, now: Date = Date()) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].snooze(until: date, now: now)
        saveAndReplan()
    }

    public func unsnooze(id: UUID, now: Date = Date()) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].unsnooze(now: now)
        saveAndReplan()
    }

    public func requestCustomSnooze(for id: UUID) {
        selectedReminderID = id
        pendingCustomSnoozeID = id
    }

    // MARK: Lists

    @discardableResult
    public func addList(name: String, colorName: String, symbol: String) -> ReminderList {
        let nextOrder = (data.lists.map(\.sortOrder).max() ?? 0) + 1
        let list = ReminderList(name: name, colorName: colorName, symbol: symbol, sortOrder: nextOrder)
        data.lists.append(list)
        saveAndReplan()
        return list
    }

    public func renameList(id: UUID, name: String) {
        guard let index = data.lists.firstIndex(where: { $0.id == id }) else { return }
        data.lists[index].name = name
        saveAndReplan()
    }

    public func deleteList(id: UUID) {
        data.deleteList(id: id)
        saveAndReplan()
    }

    // MARK: Extras (sections, templates, query lists, My Day)

    public func updateSettings(_ mutate: (inout NudgeSettings) -> Void) {
        mutate(&data.settings)
        if !data.settings.calendarDerivedEnabled { derived = [] }
        saveAndReplan()
    }

    public func setPinnedToday(id: UUID, pinned: Bool) {
        guard let index = data.reminders.firstIndex(where: { $0.id == id }) else { return }
        data.reminders[index].isPinnedToday = pinned
        data.reminders[index].updatedAt = Date()
        saveAndReplan()
        if pinned { refreshDerivedFromCalendar() }
    }

    @discardableResult
    public func addSection(listId: UUID, name: String) -> ReminderSection {
        let next = (data.sections.filter { $0.listId == listId }.map(\.sortOrder).max() ?? -1) + 1
        let section = ReminderSection(listId: listId, name: name, sortOrder: next)
        data.sections.append(section)
        saveAndReplan()
        return section
    }

    public func renameSection(id: UUID, name: String) {
        guard let index = data.sections.firstIndex(where: { $0.id == id }) else { return }
        data.sections[index].name = name
        saveAndReplan()
    }

    public func deleteSection(id: UUID) {
        for index in data.reminders.indices where data.reminders[index].sectionId == id {
            data.reminders[index].sectionId = nil
        }
        data.sections.removeAll { $0.id == id }
        saveAndReplan()
    }

    @discardableResult
    public func applyTemplate(_ template: ReminderTemplate, listId: UUID, now: Date = Date()) -> Reminder {
        let reminder = TemplateApplication.makeReminder(from: template, listId: listId, now: now)
        data.reminders.append(reminder)
        saveAndReplan()
        return reminder
    }

    public func saveAsTemplate(reminderId: UUID, name: String) {
        guard let reminder = data.reminders.first(where: { $0.id == reminderId }) else { return }
        data.templates.append(TemplateApplication.template(from: reminder, name: name))
        saveAndReplan()
    }

    public func deleteTemplate(id: UUID) {
        data.templates.removeAll { $0.id == id }
        saveAndReplan()
    }

    @discardableResult
    public func addQueryList(name: String, query: String) -> UserSmartList {
        let next = (data.queryLists.map(\.sortOrder).max() ?? -1) + 1
        let smart = UserSmartList(name: name, query: query, sortOrder: next)
        data.queryLists.append(smart)
        saveAndReplan()
        return smart
    }

    public func deleteQueryList(id: UUID) {
        data.queryLists.removeAll { $0.id == id }
        saveAndReplan()
    }

    // MARK: Settings / data

    public func setCalendarDerivedEnabled(_ enabled: Bool) {
        data.settings.calendarDerivedEnabled = enabled
        if enabled {
            refreshDerivedFromCalendar()
        } else {
            derived = []
        }
        saveAndReplan()
    }

    public func deleteAllData() {
        _ = fileStore.clear()
        data = NudgeData()
        derived = []
        selectedReminderID = nil
        pendingCustomSnoozeID = nil
        _ = fileStore.save(data)
        NotificationApplier.shared.cancelAll()
    }

    /// Fallback capture path (used when the App Group is unavailable):
    /// `nudge://add?title=…` — the title is NL-parsed here exactly like the
    /// share extension path. Any other host is ignored, duplicate query
    /// keys are first-wins (never a trap), and the text is length-capped
    /// before parsing: this URL can be invoked by any other app.
    public func handleOpenURL(_ url: URL) {
        guard CapturePolicy.isAddURL(url) else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = CapturePolicy.firstWinsQueryItems(components?.queryItems ?? [])
        let text = CapturePolicy.cappedText(items["title"] ?? items["text"] ?? "")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let parsed = CapturePolicy.cappedParsed(NLParser.parse(text, now: Date(), calendar: Calendar.current))
        _ = addParsed(parsed, listId: data.inboxList.id, dedupe: true)
    }
}
