import XCTest
import Foundation

// Tests exercise the pure Core logic directly (the test target includes
// Sources/Core). Every date is built from an injected calendar/now so the
// suite never depends on the wall clock. GMT calendar unless stated.
final class NudgeTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }
    /// Monday 2026-06-15 10:00 GMT.
    private var now: Date { date(2026, 6, 15, 10, 0) }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, calendar: Calendar? = nil) -> Date {
        let c = calendar ?? cal
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: NLParser

    func testNLTomorrow9am() {
        let p = NLParser.parse("Call mom tomorrow 9am", now: now, calendar: cal)
        XCTAssertEqual(p.title, "Call mom")
        XCTAssertEqual(p.dueDate, date(2026, 6, 16, 9, 0))
        XCTAssertFalse(p.dueIsDateOnly)
    }

    func testNLWeekdayAndPriorityAndTag() {
        let p = NLParser.parse("Submit report next Friday !1 #work", now: now, calendar: cal)
        XCTAssertEqual(p.title, "Submit report")
        XCTAssertEqual(p.priority, .high)
        XCTAssertEqual(p.tags, ["work"])
        XCTAssertEqual(p.dueDate, date(2026, 6, 19))
        XCTAssertTrue(p.dueIsDateOnly)
    }

    func testNLNextWeekdaySameDayJumpsAWeek() {
        // Today is Monday; "next Monday" is next week, plain "Monday" is today.
        XCTAssertEqual(NLParser.parse("Gym next Monday", now: now, calendar: cal).dueDate, date(2026, 6, 22))
        XCTAssertEqual(NLParser.parse("Gym Monday", now: now, calendar: cal).dueDate, date(2026, 6, 15))
    }

    func testNLEveryMonday() {
        let p = NLParser.parse("Water plants every Monday", now: now, calendar: cal)
        XCTAssertEqual(p.title, "Water plants")
        XCTAssertEqual(p.recurrence.kind, .weekly)
        XCTAssertEqual(p.recurrence.weekdays, [2])
        XCTAssertEqual(p.dueDate, date(2026, 6, 15))
        XCTAssertTrue(p.dueIsDateOnly)
    }

    func testNLRecurrencePhrases() {
        XCTAssertEqual(NLParser.parse("Stretch every day", now: now, calendar: cal).recurrence.kind, .daily)
        XCTAssertEqual(NLParser.parse("Stretch daily", now: now, calendar: cal).recurrence.kind, .daily)
        XCTAssertEqual(NLParser.parse("Pay rent monthly", now: now, calendar: cal).recurrence.kind, .monthly)
        let custom = NLParser.parse("Vitamin every 2 weeks", now: now, calendar: cal).recurrence
        XCTAssertEqual(custom.kind, .custom)
        XCTAssertEqual(custom.interval, 2)
        XCTAssertEqual(custom.customUnit, .week)
        let other = NLParser.parse("Call bank every other day", now: now, calendar: cal).recurrence
        XCTAssertEqual(other.kind, .custom)
        XCTAssertEqual(other.interval, 2)
        XCTAssertEqual(other.customUnit, .day)
    }

    func testNLTimes() {
        XCTAssertEqual(NLParser.parse("Lunch today 12:30", now: now, calendar: cal).dueDate, date(2026, 6, 15, 12, 30))
        XCTAssertEqual(NLParser.parse("Flight docs tomorrow noon", now: now, calendar: cal).dueDate, date(2026, 6, 16, 12, 0))
        XCTAssertEqual(NLParser.parse("Deploy 17:30", now: now, calendar: cal).dueDate, date(2026, 6, 15, 17, 30))
        XCTAssertEqual(NLParser.parse("Party Friday 8pm", now: now, calendar: cal).dueDate, date(2026, 6, 19, 20, 0))
        XCTAssertEqual(NLParser.parse("Meds 9:30am", now: now, calendar: cal).dueDate, date(2026, 6, 15, 9, 30))
    }

    func testNLDateOnlyAndPlainTitle() {
        let p = NLParser.parse("Buy milk", now: now, calendar: cal)
        XCTAssertEqual(p.title, "Buy milk")
        XCTAssertNil(p.dueDate)
        let dated = NLParser.parse("Dentist tomorrow", now: now, calendar: cal)
        XCTAssertTrue(dated.dueIsDateOnly)
        XCTAssertEqual(dated.dueDate, date(2026, 6, 16))
        XCTAssertEqual(NLParser.parse("Low prio !3", now: now, calendar: cal).priority, .low)
        XCTAssertEqual(NLParser.parse("Med !2", now: now, calendar: cal).priority, .medium)
        XCTAssertEqual(NLParser.parse("", now: now, calendar: cal).title, "")
    }

    // MARK: Recurrence next-due

    func testRecurrenceNextDue() {
        let daily = RecurrenceRule(kind: .daily, interval: 2)
        XCTAssertEqual(daily.nextDue(from: date(2026, 6, 15, 9), calendar: cal), date(2026, 6, 17, 9))
        let weekly = RecurrenceRule(kind: .weekly)
        XCTAssertEqual(weekly.nextDue(from: date(2026, 6, 15, 9), calendar: cal), date(2026, 6, 22, 9))
        let weeklyMon = RecurrenceRule(kind: .weekly, weekdays: [2])
        XCTAssertEqual(weeklyMon.nextDue(from: date(2026, 6, 17, 9), calendar: cal), date(2026, 6, 22, 9))
        XCTAssertNil(RecurrenceRule.none.nextDue(from: now, calendar: cal))
    }

    func testRecurrenceMonthlyEndOfMonthAndYearlyLeap() {
        let monthly = RecurrenceRule(kind: .monthly)
        XCTAssertEqual(monthly.nextDue(from: date(2026, 1, 31, 9), calendar: cal), date(2026, 2, 28, 9))
        let yearly = RecurrenceRule(kind: .yearly)
        XCTAssertEqual(yearly.nextDue(from: date(2024, 2, 29, 9), calendar: cal), date(2025, 2, 28, 9))
    }

    func testRecurrenceEndDateCutoff() {
        let rule = RecurrenceRule(kind: .daily, endDate: date(2026, 6, 17, 9))
        XCTAssertEqual(rule.nextDue(from: date(2026, 6, 16, 9), calendar: cal), date(2026, 6, 17, 9)) // on end: allowed
        XCTAssertNil(rule.nextDue(from: date(2026, 6, 17, 9), calendar: cal)) // past end: none
        let custom = RecurrenceRule(kind: .custom, interval: 3, customUnit: .day)
        XCTAssertEqual(custom.nextDue(from: date(2026, 6, 15), calendar: cal), date(2026, 6, 18))
    }

    // MARK: Duration parsing + snooze math

    func testParseDurationMatrix() {
        XCTAssertEqual(parseDuration("30m"), SnoozeDuration(amount: 30, unit: .minutes))
        XCTAssertEqual(parseDuration("90m"), SnoozeDuration(amount: 90, unit: .minutes))
        XCTAssertEqual(parseDuration("2h"), SnoozeDuration(amount: 2, unit: .hours))
        XCTAssertEqual(parseDuration("3d"), SnoozeDuration(amount: 3, unit: .days))
        XCTAssertEqual(parseDuration("1w"), SnoozeDuration(amount: 1, unit: .weeks))
        XCTAssertEqual(parseDuration("3 days"), SnoozeDuration(amount: 3, unit: .days))
        XCTAssertEqual(parseDuration("  2 Hours "), SnoozeDuration(amount: 2, unit: .hours))
        XCTAssertEqual(parseDuration("366d")?.amount, 366)
        XCTAssertEqual(parseDuration("52w")?.amount, 52)
        XCTAssertEqual(parseDuration("525600m")?.unit, .minutes)
    }

    func testParseDurationRejects() {
        for bad in ["0m", "-5m", "abc", "1.5h", "100y", "9999w", "53w", "367d", "527041m", "", "m", "10"] {
            XCTAssertNil(parseDuration(bad), "expected nil for \(bad)")
        }
    }

    func testSnoozeDurationDateMath() {
        XCTAssertEqual(SnoozeDuration(amount: 90, unit: .minutes).date(from: now, calendar: cal), date(2026, 6, 15, 11, 30))
        XCTAssertEqual(SnoozeDuration(amount: 2, unit: .hours).date(from: now, calendar: cal), date(2026, 6, 15, 12, 0))
        XCTAssertEqual(SnoozeDuration(amount: 3, unit: .days).date(from: now, calendar: cal), date(2026, 6, 18, 10, 0))
        XCTAssertEqual(SnoozeDuration(amount: 1, unit: .weeks).date(from: now, calendar: cal), date(2026, 6, 22, 10, 0))
    }

    func testSnoozePresets() {
        XCTAssertEqual(SnoozePreset.fifteenMinutes.date(from: now, calendar: cal), date(2026, 6, 15, 10, 15))
        XCTAssertEqual(SnoozePreset.oneHour.date(from: now, calendar: cal), date(2026, 6, 15, 11, 0))
        XCTAssertEqual(SnoozePreset.tonight.date(from: now, calendar: cal), date(2026, 6, 15, 20, 0))
        // After 20:00, "Tonight" is tomorrow 20:00 — never a past time.
        let late = date(2026, 6, 15, 21, 30)
        XCTAssertEqual(SnoozePreset.tonight.date(from: late, calendar: cal), date(2026, 6, 16, 20, 0))
        XCTAssertEqual(SnoozePreset.tomorrow.date(from: now, calendar: cal), date(2026, 6, 16, 10, 0))
        XCTAssertEqual(SnoozePreset.nextWeek.date(from: now, calendar: cal), date(2026, 6, 22, 10, 0))
    }

    func testSnoozeDSTSemantics() {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // Spring forward: 2026-03-08 clocks jump 02:00 -> 03:00.
        let before = date(2026, 3, 7, 12, 0, calendar: la)
        let plusDay = SnoozeDuration(amount: 1, unit: .days).date(from: before, calendar: la)
        XCTAssertEqual(la.component(.hour, from: plusDay), 12) // calendar day keeps wall time
        XCTAssertEqual(plusDay.timeIntervalSince(before), 23 * 3600)
        let plus24h = SnoozeDuration(amount: 24, unit: .hours).date(from: before, calendar: la)
        XCTAssertEqual(la.component(.hour, from: plus24h), 13) // absolute hours drift the wall clock
        // Fall back: 2026-11-01 clocks repeat 01:00.
        let beforeFall = date(2026, 10, 31, 12, 0, calendar: la)
        let plusFallDay = SnoozeDuration(amount: 1, unit: .days).date(from: beforeFall, calendar: la)
        XCTAssertEqual(plusFallDay.timeIntervalSince(beforeFall), 25 * 3600)
        XCTAssertEqual(la.component(.hour, from: plusFallDay), 12)
    }

    func testSnoozeReplaceNotStackAndUnsnooze() {
        var r = Reminder(title: "X", listId: NudgeData.inboxListID)
        r.snooze(duration: SnoozeDuration(amount: 2, unit: .hours), now: now, calendar: cal)
        XCTAssertEqual(r.snoozedUntil, date(2026, 6, 15, 12, 0))
        // Re-snoozing replaces from now — never stacks on the old snooze.
        r.snooze(duration: SnoozeDuration(amount: 30, unit: .minutes), now: date(2026, 6, 15, 11, 0), calendar: cal)
        XCTAssertEqual(r.snoozedUntil, date(2026, 6, 15, 11, 30))
        r.unsnooze(now: now)
        XCTAssertNil(r.snoozedUntil)
    }

    // MARK: Smart lists + snooze visibility

    private func reminder(_ title: String, due: Date?, snoozed: Date? = nil, completed: Date? = nil,
                          flagged: Bool = false, recurrence: RecurrenceRule = .none) -> Reminder {
        Reminder(title: title, dueDate: due, recurrence: recurrence, flagged: flagged,
                 listId: NudgeData.inboxListID, completedAt: completed, snoozedUntil: snoozed)
    }

    func testSmartTodayBoundariesAndSnoozeHiding() {
        let overdue = reminder("overdue", due: date(2026, 6, 14, 9))
        let today = reminder("today", due: date(2026, 6, 15, 18))
        let tomorrow = reminder("tomorrow", due: date(2026, 6, 16, 9))
        let snoozedOverdue = reminder("snoozed overdue", due: date(2026, 6, 14, 9), snoozed: date(2026, 6, 20, 10))
        let done = reminder("done", due: date(2026, 6, 15, 9), completed: date(2026, 6, 15, 9, 30))
        let all = [overdue, today, tomorrow, snoozedOverdue, done]
        let todayList = SmartLists.filter(.today, reminders: all, now: now, calendar: cal).map(\.title)
        XCTAssertEqual(todayList, ["overdue", "today"]) // overdue included, tomorrow/snoozed/done excluded
        let scheduled = SmartLists.filter(.scheduled, reminders: all, now: now, calendar: cal).map(\.title)
        XCTAssertEqual(scheduled, ["overdue", "today", "tomorrow"])
        // Snoozed items remain reachable in All.
        XCTAssertTrue(SmartLists.filter(.all, reminders: all, now: now, calendar: cal).map(\.title).contains("snoozed overdue"))
        // After the snooze instant, the overdue item surfaces in Today again.
        let later = date(2026, 6, 20, 11, 0)
        XCTAssertTrue(SmartLists.filter(.today, reminders: all, now: later, calendar: cal).map(\.title).contains("snoozed overdue"))
        XCTAssertEqual(SmartLists.filter(.completed, reminders: all, now: now, calendar: cal).map(\.title), ["done"])
    }

    func testSmartTimezoneBoundary() {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let localNow = date(2026, 6, 15, 23, 30, calendar: la) // still Jun 15 locally
        let due = reminder("x", due: date(2026, 6, 16, 1, 0, calendar: la))
        XCTAssertTrue(SmartLists.filter(.today, reminders: [due], now: localNow, calendar: la).isEmpty)
        let nextMorning = date(2026, 6, 16, 9, 0, calendar: la)
        XCTAssertEqual(SmartLists.filter(.today, reminders: [due], now: nextMorning, calendar: la).count, 1)
    }

    // MARK: Completion + recurrence + snooze interplay

    func testCompleteClearsSnoozeAndRecurrenceFromOriginalDue() {
        var r = reminder("Standup", due: date(2026, 6, 15, 9),
                         snoozed: date(2026, 6, 20, 10),
                         recurrence: RecurrenceRule(kind: .daily))
        r.subtasks = [Subtask(title: "notes", isCompleted: true)]
        r.complete(now: date(2026, 6, 16, 8, 0), calendar: cal)
        XCTAssertNil(r.snoozedUntil)
        XCTAssertNil(r.completedAt)
        // Next due from ORIGINAL due (Jun15 09:00 +1d), not from snoozedUntil.
        XCTAssertEqual(r.dueDate, date(2026, 6, 16, 9))
        XCTAssertEqual(r.completionCount, 1)
        XCTAssertEqual(r.subtasks.first?.isCompleted, false)
    }

    func testCompleteAfterSnoozePastBoundarySkipsMissedOccurrences() {
        // Snoozed until Jun 18; completing then skips Jun16/Jun17/Jun18 09:00
        // occurrences (already past) and lands on Jun 19 — documented rule.
        var r = reminder("Pill", due: date(2026, 6, 15, 9),
                         snoozed: date(2026, 6, 18, 10),
                         recurrence: RecurrenceRule(kind: .daily))
        r.complete(now: date(2026, 6, 18, 10, 0), calendar: cal)
        XCTAssertEqual(r.dueDate, date(2026, 6, 19, 9))
        XCTAssertEqual(r.completionCount, 1) // one completion, not one per skip
    }

    func testCompleteNonRecurringAndEndOfRule() {
        var one = reminder("Once", due: date(2026, 6, 15, 9))
        one.complete(now: now, calendar: cal)
        XCTAssertEqual(one.completedAt, now)
        var ending = reminder("Ends", due: date(2026, 6, 16, 9),
                              recurrence: RecurrenceRule(kind: .daily, endDate: date(2026, 6, 16, 9)))
        ending.complete(now: date(2026, 6, 16, 10), calendar: cal)
        XCTAssertNotNil(ending.completedAt) // final occurrence completes the series
    }

    func testSnoozeNeverShiftsCadence() {
        var r = reminder("Weekly", due: date(2026, 6, 15, 9), recurrence: RecurrenceRule(kind: .weekly))
        let originalDue = r.dueDate
        r.snooze(preset: .tomorrow, now: now, calendar: cal)
        XCTAssertEqual(r.dueDate, originalDue)
        XCTAssertEqual(r.recurrence.nextDue(from: r.dueDate!, calendar: cal), date(2026, 6, 22, 9))
    }

    // MARK: Calendar derivation

    private func event(_ id: String, title: String, start: Date, location: String = "", notes: String = "") -> CalendarEventLite {
        CalendarEventLite(id: id, title: title, startDate: start, endDate: start.addingTimeInterval(3600), location: location, notes: notes)
    }

    func testDerivationEveningBefore() {
        let e = event("e1", title: "Client visit", start: date(2026, 6, 16, 10), location: "Acme HQ")
        let derived = EventKitDerivation.derive(events: [e], now: now, calendar: cal)
        XCTAssertEqual(derived.count, 1)
        XCTAssertEqual(derived[0].kind, .eveningBefore)
        XCTAssertEqual(derived[0].fireDate, date(2026, 6, 15, 20, 0))
    }

    func testDerivationSkipsPlainTomorrowEventAndExpiredEvening() {
        let plain = event("e2", title: "Lunch", start: date(2026, 6, 16, 12))
        XCTAssertTrue(EventKitDerivation.derive(events: [plain], now: now, calendar: cal).isEmpty)
        let trip = event("e3", title: "Team trip planning", start: date(2026, 6, 16, 12))
        let lateNow = date(2026, 6, 15, 21, 0) // 20:00 already passed
        XCTAssertTrue(EventKitDerivation.derive(events: [trip], now: lateNow, calendar: cal).isEmpty)
    }

    func testDerivationFlightRuleAndNoDoubleDerivation() {
        let flight = event("f1", title: "Flight to Denver", start: date(2026, 6, 18, 14), location: "SFO Airport")
        let derived = EventKitDerivation.derive(events: [flight], now: now, calendar: cal)
        XCTAssertEqual(derived.count, 1)
        XCTAssertEqual(derived[0].kind, .flight)
        XCTAssertEqual(derived[0].fireDate, date(2026, 6, 18, 11, 0)) // 3h before
        // Flight tomorrow: flight rule only, no evening-before duplicate.
        let flightTomorrow = event("f2", title: "Flight home", start: date(2026, 6, 16, 8), location: "Airport")
        let d2 = EventKitDerivation.derive(events: [flightTomorrow], now: now, calendar: cal)
        XCTAssertEqual(d2.map(\.kind), [.flight])
    }

    func testDerivationDedupeSnoozeAndWindow() {
        let e = event("e1", title: "Visit plant", start: date(2026, 6, 16, 10), location: "Plant")
        XCTAssertTrue(EventKitDerivation.derive(events: [e], now: now, calendar: cal, manualEventIds: ["e1"]).isEmpty)
        XCTAssertTrue(EventKitDerivation.derive(events: [e], now: now, calendar: cal, snoozedUntilByEvent: ["e1": date(2026, 6, 16, 10)]).isEmpty)
        let far = event("far", title: "Flight far away", start: date(2026, 7, 5, 8), location: "Airport")
        XCTAssertTrue(EventKitDerivation.derive(events: [far], now: now, calendar: cal).isEmpty) // >14 days
        let past = event("past", title: "Visit yesterday", start: date(2026, 6, 14, 10), location: "X")
        XCTAssertTrue(EventKitDerivation.derive(events: [past], now: now, calendar: cal).isEmpty)
    }

    // MARK: Notification planning

    func testNotificationPlanDueSnoozedCompletedRecurring() {
        let due = reminder("Due", due: date(2026, 6, 16, 9))
        let snoozed = reminder("Snoozed", due: date(2026, 6, 15, 9), snoozed: date(2026, 6, 15, 12, 30))
        let done = reminder("Done", due: date(2026, 6, 16, 9), completed: date(2026, 6, 15, 10))
        let recur = reminder("Recur", due: date(2026, 6, 16, 9), recurrence: RecurrenceRule(kind: .daily))
        let past = reminder("Past", due: date(2026, 6, 14, 9))
        let planned = NotificationPlanning.plan(reminders: [due, snoozed, done, recur, past], now: now, calendar: cal)
        let ids = planned.map(\.id)
        XCTAssertTrue(ids.contains("nudge-\(due.id.uuidString)-due"))
        XCTAssertTrue(ids.contains("nudge-\(snoozed.id.uuidString)-snooze"))
        XCTAssertFalse(ids.contains("nudge-\(snoozed.id.uuidString)-due"), "snoozed reminder must not fire at original due")
        XCTAssertFalse(planned.contains { $0.reminderId == done.id })
        XCTAssertTrue(ids.contains("nudge-\(recur.id.uuidString)-next"))
        XCTAssertFalse(planned.contains { $0.reminderId == past.id })
        // Snooze notification fires at snoozedUntil.
        XCTAssertEqual(planned.first { $0.reminderId == snoozed.id }?.fireDate, date(2026, 6, 15, 12, 30))
    }

    func testNotificationPlanUnsnoozeRestoresDueAndDerived() {
        var r = reminder("R", due: date(2026, 6, 16, 9), snoozed: date(2026, 6, 15, 12))
        let derived = DerivedReminder(eventId: "e1", title: "Prep", body: "b", fireDate: date(2026, 6, 15, 20), eventStart: date(2026, 6, 16, 10), kind: .eveningBefore)
        var planned = NotificationPlanning.plan(reminders: [r], now: now, calendar: cal, derived: [derived])
        XCTAssertEqual(planned.first?.fireDate, date(2026, 6, 15, 12))
        XCTAssertTrue(planned.contains { $0.id.hasSuffix("-e1") || $0.title == "Prep" })
        r.unsnooze(now: now)
        planned = NotificationPlanning.plan(reminders: [r], now: now, calendar: cal, derived: [])
        XCTAssertEqual(planned.map(\.id), ["nudge-\(r.id.uuidString)-due"])
        XCTAssertEqual(planned.first?.fireDate, date(2026, 6, 16, 9))
    }

    // MARK: Store round-trip + quarantine

    func testStoreRoundTripAndCorruptQuarantine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-tests-\(UUID().uuidString)", isDirectory: true)
        let store = NudgeFileStore(directory: dir)
        var data = NudgeData()
        data.reminders.append(reminder("Persist me", due: date(2026, 6, 16, 9)))
        data.reminders[0].snooze(duration: SnoozeDuration(amount: 2, unit: .hours), now: now, calendar: cal)
        XCTAssertTrue(store.save(data))
        let loaded = store.load()
        XCTAssertEqual(loaded.reminders.count, 1)
        XCTAssertEqual(loaded.reminders[0].title, "Persist me")
        XCTAssertEqual(loaded.reminders[0].snoozedUntil, date(2026, 6, 15, 12, 0))
        XCTAssertTrue(loaded.lists.contains { $0.isInbox })

        // Corrupt -> empty data, quarantined once (first-wins).
        try Data("not json".utf8).write(to: store.fileURL)
        let empty = store.load()
        XCTAssertTrue(empty.reminders.isEmpty)
        guard case .decodeCorrupt(quarantined: true, quarantineAlreadyExisted: false) = store.lastLoadOutcome else {
            return XCTFail("expected quarantined outcome, got \(store.lastLoadOutcome)")
        }
        let corruptURL = dir.appendingPathComponent("nudge_data.json.corrupt")
        XCTAssertEqual(String(data: try Data(contentsOf: corruptURL), encoding: .utf8), "not json")
        try Data("{\"different\":true garbage".utf8).write(to: store.fileURL)
        _ = store.load()
        guard case .decodeCorrupt(quarantined: false, quarantineAlreadyExisted: true) = store.lastLoadOutcome else {
            return XCTFail("expected already-existed outcome, got \(store.lastLoadOutcome)")
        }
        XCTAssertEqual(String(data: try Data(contentsOf: corruptURL), encoding: .utf8), "not json")

        XCTAssertTrue(store.clear())
        XCTAssertFalse(store.storedFilesExist)
        _ = store.load()
        XCTAssertEqual(store.lastLoadOutcome, .missing)
    }

    func testInboxAppendAndDrain() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-inbox-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let parsed = NLParser.parse("Call mom tomorrow 9am", now: now, calendar: cal)
        XCTAssertTrue(InboxStore.append(parsed, directory: dir))
        let drained = InboxStore.drain(directory: dir)
        XCTAssertEqual(drained.count, 1)
        XCTAssertEqual(drained[0].title, "Call mom")
        XCTAssertTrue(InboxStore.drain(directory: dir).isEmpty)
    }

    func testDeleteListMovesRemindersToInbox() {
        var data = NudgeData()
        let list = ReminderList(name: "Work")
        data.lists.append(list)
        data.reminders.append(Reminder(title: "Stay", listId: list.id))
        data.deleteList(id: list.id)
        XCTAssertFalse(data.lists.contains { $0.id == list.id })
        XCTAssertEqual(data.reminders.first?.listId, data.inboxList.id)
        // Inbox itself is protected.
        data.deleteList(id: data.inboxList.id)
        XCTAssertTrue(data.lists.contains { $0.isInbox })
    }
}
