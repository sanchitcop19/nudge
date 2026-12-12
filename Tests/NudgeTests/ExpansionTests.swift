import XCTest
import Foundation

final class ExpansionTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }
    private var now: Date { date(2026, 6, 15, 10, 0) } // Monday

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func reminder(_ title: String, due: Date? = nil, priority: Priority = .none,
                          flagged: Bool = false, tags: [String] = [], listId: UUID? = nil,
                          estimated: Int? = nil, snoozed: Date? = nil) -> Reminder {
        Reminder(title: title, dueDate: due, flagged: flagged, priority: priority, tags: tags,
                 listId: listId ?? NudgeData.inboxListID, snoozedUntil: snoozed, estimatedMinutes: estimated)
    }

    // MARK: Query language

    func testQueryParse() {
        XCTAssertEqual(QueryLists.parse("today p1 #work"), [.today, .priority(.high), .tag("work")])
        XCTAssertEqual(QueryLists.parse("next 7 days"), [.nextDays(7)])
        XCTAssertEqual(QueryLists.parse("list:Errands"), [.listName("Errands")])
        XCTAssertEqual(QueryLists.parse("overdue flagged"), [.overdue, .flagged])
        XCTAssertEqual(QueryLists.parse("groceries"), [.keyword("groceries")])
    }

    func testQueryEvaluate() {
        let work = ReminderList(name: "Work")
        let lists = [NudgeData().inboxList, work]
        let urgent = reminder("Ship it", due: date(2026, 6, 15, 9), priority: .high, tags: ["work"], listId: work.id)
        let later = reminder("Later", due: date(2026, 6, 20, 9), tags: ["work"], listId: work.id)
        let overdueFlaggedSnoozed = reminder("Old", due: date(2026, 6, 10, 9), flagged: true, snoozed: date(2026, 6, 22, 9))
        let all = [urgent, later, overdueFlaggedSnoozed]
        XCTAssertEqual(QueryLists.evaluate("today p1 #work", reminders: all, lists: lists, now: now, calendar: cal).map(\.title), ["Ship it"])
        XCTAssertEqual(QueryLists.evaluate("list:Work next 7 days", reminders: all, lists: lists, now: now, calendar: cal).map(\.title), ["Ship it", "Later"])
        // Snoozed-future overdue is hidden from overdue, like Today.
        XCTAssertTrue(QueryLists.evaluate("overdue", reminders: all, lists: lists, now: now, calendar: cal).isEmpty)
        XCTAssertEqual(QueryLists.evaluate("flagged", reminders: all, lists: lists, now: now, calendar: cal).map(\.title), ["Old"])
        XCTAssertEqual(QueryLists.evaluate("ship", reminders: all, lists: lists, now: now, calendar: cal).map(\.title), ["Ship it"])
    }

    // MARK: Matrix

    func testMatrixQuadrants() {
        XCTAssertEqual(EisenhowerMatrix.quadrant(for: reminder("a", due: date(2026, 6, 15, 9), priority: .high), now: now, calendar: cal), .doNow)
        XCTAssertEqual(EisenhowerMatrix.quadrant(for: reminder("b", due: date(2026, 6, 29, 9), flagged: true), now: now, calendar: cal), .schedule)
        XCTAssertEqual(EisenhowerMatrix.quadrant(for: reminder("c", due: date(2026, 6, 16, 9)), now: now, calendar: cal), .delegate)
        XCTAssertEqual(EisenhowerMatrix.quadrant(for: reminder("d", due: date(2026, 6, 29, 9)), now: now, calendar: cal), .delete)
        XCTAssertEqual(EisenhowerMatrix.quadrant(for: reminder("e"), now: now, calendar: cal), .delete)
    }

    func testMatrixClassifyExcludesCompletedSnoozed() {
        var done = reminder("done", due: date(2026, 6, 15, 9), priority: .high)
        done.completedAt = now
        let snoozed = reminder("snz", due: date(2026, 6, 15, 9), priority: .high, snoozed: date(2026, 6, 20, 9))
        let open = reminder("open", due: date(2026, 6, 15, 9), priority: .high)
        let grouped = EisenhowerMatrix.classify([done, snoozed, open], now: now, calendar: cal)
        XCTAssertEqual(grouped[.doNow]?.map(\.title), ["open"])
        XCTAssertEqual(grouped[.delete]?.count, 0)
    }

    // MARK: Timeline placement

    func testTimelineSlotsOverlapAndTotals() {
        let a = reminder("A", due: date(2026, 6, 15, 9), estimated: 60)
        let b = reminder("B", due: date(2026, 6, 15, 9, 30), estimated: 30)
        let noEstimate = reminder("C", due: date(2026, 6, 15, 12))
        let event = CalendarEventLite(id: "ev", title: "Meeting", startDate: date(2026, 6, 15, 14), endDate: date(2026, 6, 15, 15))
        let slots = DayTimeline.slots(reminders: [b, a, noEstimate], events: [event], day: now, calendar: cal)
        XCTAssertEqual(slots.map(\.title), ["A", "B", "C", "Meeting"])
        XCTAssertTrue(slots[0].overlaps && slots[1].overlaps)
        XCTAssertFalse(slots[2].overlaps)
        XCTAssertTrue(slots[3].isCalendarEvent)
        XCTAssertEqual(slots[2].estimatedMinutes, 30) // default when no estimate
        XCTAssertEqual(DayTimeline.totalPlannedMinutes(reminders: [a, b, noEstimate], day: now, calendar: cal), 120)
    }

    func testTimelineFirstFit() {
        let dayStart = date(2026, 6, 15, 9)
        let dayEnd = date(2026, 6, 15, 17)
        let occupied = [(date(2026, 6, 15, 10), date(2026, 6, 15, 11)), (date(2026, 6, 15, 9), date(2026, 6, 15, 10))]
        XCTAssertEqual(DayTimeline.firstFit(durationMinutes: 60, occupied: occupied, dayStart: dayStart, dayEnd: dayEnd), date(2026, 6, 15, 11))
        XCTAssertNil(DayTimeline.firstFit(durationMinutes: 600, occupied: occupied, dayStart: dayStart, dayEnd: dayEnd))
        XCTAssertEqual(DayTimeline.firstFit(durationMinutes: 30, occupied: [], dayStart: dayStart, dayEnd: dayEnd), dayStart)
    }

    // MARK: Nag planning

    func testNagPlanRepeatsAndStopsOnComplete() {
        var r = reminder("Nag me", due: date(2026, 6, 15, 12))
        r.nagIntervalMinutes = 10
        let planned = NotificationPlanning.plan(reminders: [r], now: now, calendar: cal)
        let nags = planned.filter { $0.id.contains("-nag-") }
        XCTAssertEqual(nags.count, NotificationPlanning.maxNagRepeats)
        XCTAssertEqual(nags.first?.fireDate, date(2026, 6, 15, 12, 10))
        XCTAssertEqual(nags.last?.fireDate, date(2026, 6, 15, 13, 40))
        // Master toggle off -> no nags.
        let off = NotificationPlanning.plan(reminders: [r], now: now, calendar: cal, nagMasterEnabled: false)
        XCTAssertTrue(off.filter { $0.id.contains("-nag-") }.isEmpty)
        // Completed -> nothing at all (nags stop because the plan is empty).
        r.complete(now: now, calendar: cal)
        XCTAssertTrue(NotificationPlanning.plan(reminders: [r], now: now, calendar: cal).isEmpty)
    }

    // MARK: Streaks

    func testStreaks() {
        let history = [date(2026, 6, 15, 8), date(2026, 6, 14, 8), date(2026, 6, 13, 8), date(2026, 6, 10, 8)]
        XCTAssertEqual(RecurrenceStreaks.currentStreak(history: history, now: now, calendar: cal), 3)
        XCTAssertEqual(RecurrenceStreaks.lastSevenDots(history: history, now: now, calendar: cal),
                       [false, true, false, false, true, true, true]) // Jun 9...15
        // Yesterday-only streak still counts (today in progress).
        XCTAssertEqual(RecurrenceStreaks.currentStreak(history: [date(2026, 6, 14, 23)], now: now, calendar: cal), 1)
        XCTAssertEqual(RecurrenceStreaks.currentStreak(history: [date(2026, 6, 12, 8)], now: now, calendar: cal), 0)
        XCTAssertEqual(RecurrenceStreaks.currentStreak(history: [], now: now, calendar: cal), 0)
    }

    func testCompletionFeedsStreakHistory() {
        var r = Reminder(title: "Daily", dueDate: date(2026, 6, 15, 9), recurrence: RecurrenceRule(kind: .daily), listId: NudgeData.inboxListID)
        r.complete(now: now, calendar: cal)
        XCTAssertEqual(r.completionHistory, [now])
        XCTAssertEqual(RecurrenceStreaks.currentStreak(history: r.completionHistory, now: now, calendar: cal), 1)
    }

    // MARK: Templates

    func testTemplateApplicationAndCapture() {
        let template = ReminderTemplate(name: "Packing", title: "Pack", subtaskTitles: ["Charger", "Docs"], priority: .medium, tags: ["travel"], estimatedMinutes: 45)
        let made = TemplateApplication.makeReminder(from: template, listId: NudgeData.inboxListID, now: now)
        XCTAssertEqual(made.title, "Pack")
        XCTAssertEqual(made.subtasks.map(\.title), ["Charger", "Docs"])
        XCTAssertTrue(made.subtasks.allSatisfy { !$0.isCompleted })
        XCTAssertNil(made.completedAt)
        XCTAssertNil(made.snoozedUntil)
        XCTAssertNil(made.dueDate)
        XCTAssertEqual(made.estimatedMinutes, 45)

        var original = reminder("Original", due: date(2026, 6, 20, 9), estimated: 15)
        original.subtasks = [Subtask(title: "one", isCompleted: true)]
        let captured = TemplateApplication.template(from: original, name: "Saved")
        XCTAssertEqual(captured.subtaskTitles, ["one"])
        XCTAssertEqual(TemplateApplication.makeReminder(from: captured, listId: NudgeData.inboxListID, now: now).subtasks.first?.isCompleted, false)
        XCTAssertTrue(ReminderTemplate.seedTemplates().contains { $0.name == "Packing" })
        XCTAssertTrue(ReminderTemplate.seedTemplates().contains { $0.name == "Weekly review" })
    }

    // MARK: Widget action core

    func testWidgetCompleteAndSnoozeCore() {
        var data = NudgeData()
        var recurring = Reminder(title: "Recur", dueDate: date(2026, 6, 15, 9), recurrence: RecurrenceRule(kind: .daily), listId: data.inboxList.id)
        data.reminders.append(recurring)
        recurring.id = data.reminders[0].id
        let id = data.reminders[0].id
        XCTAssertTrue(WidgetActions.snoozeReminder(id: id, duration: SnoozeDuration(amount: 30, unit: .minutes), in: &data, now: now, calendar: cal))
        XCTAssertEqual(data.reminders[0].snoozedUntil, date(2026, 6, 15, 10, 30))
        XCTAssertTrue(WidgetActions.completeReminder(id: id, in: &data, now: now, calendar: cal))
        XCTAssertNil(data.reminders[0].snoozedUntil)
        XCTAssertEqual(data.reminders[0].dueDate, date(2026, 6, 16, 9)) // rolled from original due
        XCTAssertFalse(WidgetActions.completeReminder(id: UUID(), in: &data, now: now, calendar: cal))
        XCTAssertFalse(WidgetActions.snoozeReminder(id: id, duration: SnoozeDuration(amount: 99999, unit: .weeks), in: &data, now: now, calendar: cal))
    }

    // MARK: Extras round-trip through the store data model

    func testExtrasPersistInDataModel() throws {
        var data = NudgeData()
        data.settings.matrixEnabled = false
        data.queryLists.append(UserSmartList(name: "Urgent", query: "today p1"))
        data.sections.append(ReminderSection(listId: data.inboxList.id, name: "Soon"))
        var r = reminder("X", due: date(2026, 6, 15, 9), estimated: 30)
        r.sectionId = data.sections[0].id
        r.nagIntervalMinutes = 15
        r.isPinnedToday = true
        data.reminders.append(r)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(NudgeData.self, from: encoder.encode(data))
        XCTAssertFalse(decoded.settings.matrixEnabled)
        XCTAssertEqual(decoded.queryLists.first?.query, "today p1")
        XCTAssertEqual(decoded.reminders.first?.estimatedMinutes, 30)
        XCTAssertEqual(decoded.reminders.first?.sectionId, data.sections[0].id)
        XCTAssertEqual(decoded.reminders.first?.nagIntervalMinutes, 15)
        XCTAssertTrue(decoded.reminders.first?.isPinnedToday == true)
        XCTAssertFalse(decoded.templates.isEmpty) // seeds present
    }
}
