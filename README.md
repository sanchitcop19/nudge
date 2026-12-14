# Nudge

Automatic reminders for iPhone, iPad, and Mac — native Swift/SwiftUI, local-first, no account, no server, no third-party dependencies.

Nudge focuses on **automatic capture**: reminders should appear without manual data entry whenever possible — from your calendar, from anything you share to it, from Siri/Shortcuts, and from a quick-add line that understands plain English.

## Features

- **Lists** — custom lists (name, colour, symbol) plus smart lists: Today, Scheduled, Flagged, All, Completed. Deleting a custom list moves its reminders to the always-present **Inbox** list; reminders are never deleted with a list.
- **Reminders** — title, notes, due date/time (or date-only), recurrence (daily/weekly/monthly/yearly, custom every-N with weekday choices and an optional end date), subtasks with their own completion, flag, priority (none/low/medium/high), tags, list assignment, and iOS place triggers (arrive/leave a searched place).
- **Quick-add natural language** — one line, parsed by a pure tested parser:
  - Dates: `today`, `tomorrow`, `next week`, weekday names and `next Friday` (a plain weekday is the next occurrence on/after today; `next <weekday>` said on that day means a week later)
  - Times: `9am`, `9:30pm`, `17:30`, `noon`, `midnight` (no time ⇒ date-only; a time with no date means today)
  - Recurrence: `every Monday`, `every day/week/month/year`, `every 2 weeks`, `every other day`, `daily`/`weekly`/`monthly`/`yearly`
  - Marks: `#tag`, `!1`/`!2`/`!3` and `!high`/`!med`/`!low`
  - Examples: `Call mom tomorrow 9am` · `Water plants every Monday` · `Submit report next Friday !1 #work`
- **Snooze (presets + custom durations)** — see below.
- **Search** across titles, notes, tags, and subtasks; sorting by due date (default), priority, title, or date added.
- **Widgets** — “Due today” in small and medium families, on iOS and macOS, using the same Today filtering as the app.
- **Settings** — calendar-derivation toggle, notification status, plain-language permission explanations, store location, and delete-all-data (with confirmation).
- **Design** — native SwiftUI, system materials, adaptive light/dark, SF Symbols, haptics on complete (iOS), `⌘N` for a new reminder and `⌘⇧S` for custom snooze on Mac. No liquid-glass styling.

## Snooze: presets and custom durations

Every reminder row (long-press / right-click, plus swipe actions on iOS) has a **Snooze** submenu: 15 minutes, 1 hour, Tonight (next 20:00), Tomorrow, Next week, and **Custom…**. On Mac, `⌘⇧S` opens the same custom sheet for the selected reminder.

The custom sheet offers an amount (stepper + numeric field) × unit (minutes/hours/days/weeks), quick chips (`30m`, `2h`, `3d`), and a live preview — “Snoozed until Tue, Dec 15 · 9:41 AM”. A shared pure helper, `parseDuration` (`"30m"`, `"2h"`, `"90m"`, `"3d"`, `"1w"`, `"3 days"`), powers the chips and validation; zero, negative, fractional, unknown, or over-~1-year values are rejected inline (the confirm button disables) and never crash.

Semantics (implemented in `Sources/Core` and covered by unit tests):

- Snoozing sets `snoozedUntil = now + duration` and **never changes the due date**, so recurrence cadence is untouched. Re-snoozing replaces the previous snooze from *now* — it never stacks.
- While `snoozedUntil` is in the future the reminder is hidden from **Today** (including overdue counts) and **Scheduled**, stays visible in All/Flagged/its list with a “Snoozed until …” caption and one-tap **Unsnooze**, and its notification fires at `snoozedUntil` instead of the due date. Once that instant passes, the original due date surfaces again automatically.
- Completing a snoozed reminder clears the snooze. The next recurrence is computed from the **original due date**, never from `snoozedUntil`. Clarification rule: if that next occurrence is already past at completion time (you snoozed beyond it), missed occurrences are skipped forward until the next due date is strictly after now, and the completion count still increments exactly once.
- Minutes and hours are **absolute** elapsed time; days and weeks are **calendar** additions (same wall-clock time across DST, so a “1 day” snooze over spring-forward is 23 hours is deliberate and tested in `America/Los_Angeles`).

## Automatic sources (the point of Nudge)

1. **Calendar-derived prep reminders (EventKit, read-only).** With the Settings toggle on (default) and calendar permission granted — requested only in Settings, with the reason shown first — Nudge reads the next 14 days of events and projects read-only prep reminders by documented pure rules (`EventKitDerivation`):
   - **Flight-like events** (title/location/notes mention a flight, boarding, ✈, or an airport) → remind **3 hours before** the event.
   - **Events tomorrow** with a location or travel keyword (trip/travel/conference/visit/…) → remind **today at 20:00**.
   Derived items are recomputed on launch/foreground and are never stored copies: deleting or moving the calendar event removes/moves the derivation. Completing a derived item hides that derivation locally by event id until the event starts. Nothing is ever written back to your calendar.
2. **Share extension.** Share text or a URL to Nudge from any app: the extension NL-parses it, saves it automatically (no confirmation screen; a bare title with no confident date is saved due now in Inbox), appends it to a shared App Group inbox, and dismisses itself. The main app drains the inbox on launch/foreground.
3. **Siri / Shortcuts.** An `AddReminderIntent` (“Add reminder in Nudge”, “…details…”) runs the same NL parser, saves, and re-plans notifications.
4. **Notifications** are re-planned automatically on every mutation (due date, snooze, recurrence next occurrence, calendar derivations). Location triggers (iOS only) use region monitoring for place reminders you create; on macOS the editor field is disabled with that reason shown, and any stored trigger is kept but does not fire on the Mac.
5. **Widgets** read the same local store file and apply the same Today rules.

### App Group trade-off

The app, widget, and share extension exchange data through the App Group `group.dev.sanchit.nudge` (one shared JSON file). If a future signing setup makes the group container unavailable, the store falls back to each app's own container (the widget then shows an honest empty state plus a deep link) and the `nudge://add?title=…` URL-scheme path covers manual handoff. This fallback is implemented, not faked.

## Views & extras (all toggleable in Settings)

Every differentiator below lives behind **Settings → Views & extras** and can be removed without affecting core lists/reminders. Headline extras default **ON**.

| Extra | Default | What it does |
|---|---|---|
| Eisenhower matrix | On | Do / Schedule / Delegate / Delete quadrants from due date (urgent = today/tomorrow/overdue) × importance (high priority or flagged). Pure rules in `EisenhowerMatrix`. |
| Day timeline | On | Hour-ribbon time-blocking (Structured-style): reminders with duration estimates slot beside EventKit calendar blocks; drag a reminder onto an hour (or use ←/→) to reschedule; overlaps are flagged, never silently moved; footer shows total planned time today. |
| My Day | On | A curated pinned-for-today list (Microsoft To Do / Any.do “My Day” ritual, minus the morning walkthrough). Pin from any row menu. |
| Interactive widgets | On | The Today widget’s top item can be **Done**, snoozed 15m / 1h / Tomorrow, right from the widget (AppIntent buttons, small + medium, iOS and macOS) — plus a Custom… duration entry from the app’s row menus (widgets can’t host a sheet; honest platform limit). |
| Focus timer | On | Per-reminder 15/25/50-minute countdown launched from the row menu, with a completion notification. In-app only in v1 — no Live Activity (deferred, see competitor doc). |
| Nag mode | On (master) | Per-reminder “remind me until done”: repeat every 5–60 minutes (up to 10) after the effective fire date until completed. Due/Alarmed mechanic, pure-planned. |
| Templates | On | Save any reminder (+ subtasks) as a template; apply in one tap. Seeded: **Packing**, **Weekly review**. |
| Attachments | On | Photos (PhotosPicker) and files (file importer) copied into `Attachments/` beside the store, shown in the editor; deleted with their reminder. |
| Voice quick-add | On | Mic button in quick-add → on-device Speech recognition when available → the same NL parser. Permission asked in-context; unavailable/denied degrades to a plain message and typing still works. |
| Recurrence streaks | On | Flame + N-day streak in row meta for recurring reminders, and last-7-completions dots in the editor (day-based, pure logic). |
| Sections | On | Collapsible group headers inside a list (add via the list’s ⋯ menu; rename/delete from the section header). Deleting a section unassigns its reminders, never deletes them. |

**Saved filters (query lists)** are core, not gated: user-defined smart lists from a tiny grammar — space-separated ANDed terms: `today`, `overdue`, `flagged`, `p1|p2|p3`, `#tag`/`tag:x`, `list:Name`, `next 7 days`, `nodate`, plus keyword search. Example: `today p1 #work`. Parser/evaluator is pure and unit-tested (`QueryLists.swift`).

**Duration estimates** (editor, 15–120 min) drive timeline placement and the “planned today” total; reminders without an estimate take a 30-minute display slot only.

Competitor research behind this set — Apple Reminders, Things 3, Todoist, TickTick, Microsoft To Do, Google Tasks, Any.do, Structured, Due, Alarmed, Sorted³, Fantastical, OmniFocus — is in [`docs/COMPETITOR_FEATURES.md`](docs/COMPETITOR_FEATURES.md) with per-app implemented/deferred verdicts (shared lists/CloudKit, email-to-list, and third-party import are deferred with reasons there, not faked).

## Design

- **Home surfaces, not buried settings:** My Day, Day timeline, and Matrix sit in the sidebar “Views” section beside smart lists; extras toggles live in Settings.
- **Gesture-first rows:** swipe (right-to-left) to complete/delete; swipe the opposite way for snooze chips (15m, 1h, Custom…); long-press/right-click opens the full menu (snooze presets + Custom…, pin to My Day, focus, template, flag, edit). Drag between timeline hours to reschedule; `⌘N` new reminder, `⌘⇧S` custom snooze, `←`/`→` move the selected timeline item on Mac.
- **Satisfying completion:** spring checkmark bounce + a subtle sparkle burst and (iOS) success haptic; recurring completions grow a streak flame. `accessibilityReduceMotion` disables the animation.
- **One-thumb quick-add:** big touch targets, rotating NL example placeholders, mic dictation beside the field.
- **Honest empty states:** each empty view teaches exactly one gesture in one sentence, with a single SF Symbol — no marketing walls.
- **Accessibility/system fit:** Dynamic Type throughout, labelled custom controls (complete buttons, timeline slots, hour drop targets), native materials, adaptive light/dark, no liquid-glass styling, no third-party code.

## Privacy & storage

Everything is one JSON file in the app's container (App Group when available) — no account, no server, no analytics. The Settings screen shows the exact path. If the file is ever corrupt, Nudge quarantines the unreadable bytes (first quarantine wins, never overwritten), starts empty, and never crashes; delete-all-data removes the quarantine too. **v1 has no iCloud/CloudKit sync** — that is a deliberate follow-up, not a silent promise.

## Permissions, in plain language

- **Calendar** (optional, Settings toggle): read upcoming events to suggest prep reminders. Read-only.
- **Notifications**: so due dates, snoozes, and prep reminders alert you on time. Asked for only in Settings.
- **Location** (iOS, only when you set a place reminder): arrive/leave notifications for places *you* choose via MapKit search. Nothing else is tracked.

## Building

Requirements: Xcode 17+ (iOS 17 / macOS 14 deployment targets) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate   # creates Nudge.xcodeproj from project.yml (gitignored)
open Nudge.xcodeproj
```

- Schemes: **NudgeiOS** (iPhone/iPad app + widget + share extension; carries the unit-test target), **Nudgemac** (Mac app + widget).
- Signing: team `6FBCL8RW44`, automatic signing. Bundle IDs: `dev.sanchit.nudge` (iOS), `dev.sanchit.nudge.mac` (macOS), `dev.sanchit.nudge.widget` (iOS widget), `dev.sanchit.nudge.mac.widget` (mac widget), `dev.sanchit.nudge.share` (share extension).
- Versions: marketing `1.0.0`, build `1` — this is the first version train; no App Store Connect record exists yet, so there is no build-number bump conflict.
- App icon: `python3 tools/make_icon.py` regenerates the asset-catalog PNGs (stdlib-only).

For quick verification without a device, unsigned builds work:

```sh
xcodebuild test  -scheme NudgeiOS -destination 'platform=iOS Simulator,name=iPhone 17'
xcodebuild build -scheme Nudgemac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

### Xcode Cloud follow-up (one-time, manual by necessity)

1. Create the App Store Connect app record for `dev.sanchit.nudge` (and note the macOS record for `dev.sanchit.nudge.mac` is a separate platform record).
2. In Xcode Cloud, point a workflow at the **NudgeiOS** scheme (and a second for **Nudgemac**), with the stored `.xcodeproj` generated by a `ci_scripts/ci_post_clone.sh` that installs/runs XcodeGen first — the `.xcodeproj` is gitignored, so the clone step must regenerate it.
3. Keep `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in `project.yml` as the single version source; bump the build number above anything already uploaded for the 1.0.0 train before uploading.

## Follow-ups (not in v1)

- iCloud/CloudKit sync (currently local-only by design), watch app, screenshot sets, and on-device verification of notification timing precision and background region monitoring.

## License

No license file — matching the owner's other repositories (Sundial, Contacts), which also ship without one. All rights reserved unless stated otherwise.
