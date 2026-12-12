import SwiftUI
import UserNotifications

/// Settings: automatic sources, permission explanations (plain language —
/// every permission is asked here, in context, never on launch), and data.
public struct SettingsView: View {
    @ObservedObject private var store: ReminderStore
    @ObservedObject private var calendarService: CalendarService

    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var calendarReasonExpanded = false
    @State private var confirmingDeleteAll = false

    public init(store: ReminderStore) {
        _store = ObservedObject(wrappedValue: store)
        _calendarService = ObservedObject(wrappedValue: store.calendarService)
    }

    public var body: some View {
        NavigationStack {
            Form {
                calendarSection
                notificationsSection
                extrasSection
                automaticSection
                dataSection
                aboutSection
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task { await refreshNotificationStatus() }
            .alert("Delete all data?", isPresented: $confirmingDeleteAll) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Everything", role: .destructive) { store.deleteAllData() }
            } message: {
                Text("This permanently deletes every list and reminder stored on this device, including any quarantined file. This cannot be undone.")
            }
        }
        .frame(minWidth: 420, minHeight: 520)
    }

    private var calendarSection: some View {
        Section("Calendar prep reminders") {
            Toggle("Suggest prep reminders from my calendar", isOn: Binding(
                get: { store.data.settings.calendarDerivedEnabled },
                set: { store.setCalendarDerivedEnabled($0) }))
            LabeledContent("Calendar access", value: calendarService.statusText)
            Text("When allowed, Nudge reads upcoming events and suggests a prep reminder the evening before a trip-like event, or 3 hours before a flight. These suggestions are read-only projections — deleting the calendar event removes the suggestion, and nothing is written back to your calendar.")
                .font(.caption).foregroundStyle(.secondary)
            if !calendarService.isAuthorized {
                if calendarService.authorizationStatus == .notDetermined {
                    Button("Allow calendar access") {
                        Task {
                            _ = await calendarService.requestAccess()
                            store.refreshDerivedFromCalendar()
                            store.rescheduleNotifications()
                        }
                    }
                } else {
                    Text("Calendar access is off. Turn it on in system Settings → Privacy & Security → Calendars if you'd like prep reminders.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var notificationsSection: some View {
        Section("Notifications") {
            LabeledContent("Status", value: notificationStatusText)
            Text("Due-date, snooze, and calendar prep notifications are scheduled automatically whenever reminders change. Nudge only asks for permission here, in Settings — never on launch.")
                .font(.caption).foregroundStyle(.secondary)
            if notificationStatus == .notDetermined {
                Button("Allow notifications") {
                    Task {
                        _ = await NotificationApplier.shared.requestAuthorization()
                        await refreshNotificationStatus()
                        store.rescheduleNotifications()
                    }
                }
            }
        }
    }

    private var extrasSection: some View {
        Section("Views & extras") {
            Text("Every differentiator below can be turned off here without touching your lists or reminders.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Eisenhower matrix view", isOn: settingBinding(\.matrixEnabled))
            Toggle("Day timeline (time-blocking)", isOn: settingBinding(\.timelineEnabled))
            Toggle("My Day pinned list", isOn: settingBinding(\.myDayEnabled))
            Toggle("Interactive widget buttons (complete/snooze)", isOn: settingBinding(\.interactiveWidgetsEnabled))
            Toggle("Focus timer per reminder", isOn: settingBinding(\.focusTimerEnabled))
            Toggle("Nag mode master switch (per-reminder in the editor)", isOn: settingBinding(\.nagEnabled))
            Toggle("Templates", isOn: settingBinding(\.templatesEnabled))
            Toggle("Attachments", isOn: settingBinding(\.attachmentsEnabled))
            Toggle("Voice quick-add", isOn: settingBinding(\.voiceEnabled))
            Toggle("Recurrence streaks", isOn: settingBinding(\.streaksEnabled))
            Toggle("Sections within lists", isOn: settingBinding(\.sectionsEnabled))
        }
    }

    private func settingBinding(_ keyPath: WritableKeyPath<NudgeSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.data.settings[keyPath: keyPath] },
                set: { newValue in store.updateSettings { $0[keyPath: keyPath] = newValue } })
    }

    private var automaticSection: some View {
        Section("Automatic capture") {
            Label("Share sheet: send text or a link to Nudge and it's parsed and saved — no confirmation screen.", systemImage: "square.and.arrow.up")
            Label("Siri / Shortcuts: \u{201C}Add reminder in Nudge\u{201D} with a title like \u{201C}Call mom tomorrow 9am\u{201D}.", systemImage: "mic")
            Label("Widgets show what's due today on Home Screen and Lock Screen.", systemImage: "rectangle.on.rectangle")
            Text("There is no account and no sync in this version: everything lives in one local file (see Data below).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var dataSection: some View {
        Section("Data") {
            LabeledContent("Stored in", value: store.fileStore.directory.path)
                .font(.caption)
                .textSelection(.enabled)
            Text("One JSON file on this device (shared with Nudge's widget and share extension through an App Group when available). If that file is ever corrupt, Nudge keeps a quarantined copy and starts empty instead of crashing — the quarantine is deleted only when you delete all data.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Delete All Data", role: .destructive) { confirmingDeleteAll = true }
        }
    }

    private var aboutSection: some View {
        Section("Permissions, in plain language") {
            Text("Calendar: lets Nudge see upcoming event titles, times, and places so it can suggest prep reminders. Read-only; Nudge never edits events.")
            Text("Notifications: so due reminders and snoozes can alert you on time.")
            #if os(iOS)
            Text("Location: only for place reminders you create yourself (arrive/leave a place). Nudge doesn't track you in the background for anything else.")
            #else
            Text("Location: place reminders can be created on iPhone/iPad; on Mac the field is disabled with that reason shown.")
            #endif
        }
        .font(.caption)
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .notDetermined: return "Not asked yet"
        case .denied: return "Denied in system Settings"
        case .authorized: return "Allowed"
        case .provisional: return "Allowed (provisional)"
        case .ephemeral: return "Allowed (ephemeral)"
        @unknown default: return "Unknown"
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationApplier.shared.authorizationStatus()
    }
}
