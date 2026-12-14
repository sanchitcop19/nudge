import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Interactive intents (run in the widget extension, no app open)

/// Completes (or rolls over) a reminder from the widget. Uses the same
/// pure `WidgetActions` core as the app, then re-plans notifications.
struct CompleteReminderIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete Reminder"
    @Parameter(title: "Reminder ID") var reminderID: String

    func perform() async throws -> some IntentResult {
        await mutate { data, now in
            WidgetActions.completeReminder(id: UUID(uuidString: reminderID) ?? UUID(), in: &data, now: now, calendar: Calendar.current)
        }
        return .result()
    }
}

struct SnoozeReminderIntent: AppIntent {
    static var title: LocalizedStringResource = "Snooze Reminder"
    @Parameter(title: "Reminder ID") var reminderID: String
    @Parameter(title: "Preset") var presetRaw: String

    func perform() async throws -> some IntentResult {
        let preset = SnoozePreset(rawValue: presetRaw) ?? .fifteenMinutes
        await mutate { data, now in
            WidgetActions.snoozeReminder(id: UUID(uuidString: reminderID) ?? UUID(), preset: preset, in: &data, now: now, calendar: Calendar.current)
        }
        return .result()
    }
}

private func completeIntent(_ id: String) -> CompleteReminderIntent {
    var intent = CompleteReminderIntent()
    intent.reminderID = id
    return intent
}

private func snoozeIntent(_ id: String, _ preset: SnoozePreset) -> SnoozeReminderIntent {
    var intent = SnoozeReminderIntent()
    intent.reminderID = id
    intent.presetRaw = preset.rawValue
    return intent
}

private func mutate(_ change: (inout NudgeData, Date) -> Void) async {
    let fileStore = NudgeFileStore()
    var data = NudgeData()
    // Whole load-modify-save inside the cross-process store lock so a
    // concurrent app/Siri write cannot be clobbered by our stale copy.
    fileStore.withLock {
        data = fileStore.load()
        change(&data, Date())
        _ = fileStore.save(data)
    }
    let planned = NotificationPlanning.plan(reminders: data.reminders, now: Date(),
                                            calendar: Calendar.current,
                                            nagMasterEnabled: data.settings.nagEnabled)
    await NotificationApplier.shared.sync(planned: planned)
    WidgetCenter.shared.reloadAllTimelines()
}

// MARK: - Timeline

struct NudgeEntry: TimelineEntry {
    var date: Date
    var titles: [String]
    var totalCount: Int
    var firstID: String?
    var firstTitle: String?
    var interactiveEnabled: Bool = true
    var isPlaceholder: Bool = false
}

struct NudgeProvider: TimelineProvider {
    func placeholder(in context: Context) -> NudgeEntry {
        NudgeEntry(date: Date(), titles: ["Call mom", "Submit report"], totalCount: 2,
                   firstID: nil, firstTitle: "Call mom", isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (NudgeEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NudgeEntry>) -> Void) {
        let now = Date()
        var entries: [NudgeEntry] = []
        for offset in 0..<12 {
            entries.append(entry(at: now.addingTimeInterval(TimeInterval(offset * 3600))))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func currentEntry() -> NudgeEntry { entry(at: Date()) }

    private func entry(at date: Date) -> NudgeEntry {
        let store = NudgeFileStore()
        let data = store.load()
        let today = SmartLists.filter(.today, reminders: data.reminders, now: date, calendar: Calendar.current)
        return NudgeEntry(date: date,
                          titles: today.prefix(6).map(\.title),
                          totalCount: today.count,
                          firstID: today.first?.id.uuidString,
                          firstTitle: today.first?.title,
                          interactiveEnabled: data.settings.interactiveWidgetsEnabled)
    }
}

struct NudgeWidgetView: View {
    var entry: NudgeEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bell.badge.fill").foregroundStyle(.orange)
                Text("Due today").font(.headline)
                Spacer()
                Text("\(entry.totalCount)").font(.headline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if entry.titles.isEmpty {
                Text("Nothing due — enjoy the quiet.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(Array(entry.titles.prefix(family == .systemSmall ? 2 : 4).enumerated()), id: \.offset) { _, title in
                    Label(title, systemImage: "circle")
                        .font(.subheadline)
                        .lineLimit(1)
                }
                if entry.totalCount > entry.titles.prefix(family == .systemSmall ? 2 : 4).count {
                    Text("+\(entry.totalCount - entry.titles.prefix(family == .systemSmall ? 2 : 4).count) more in Nudge")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if entry.interactiveEnabled, let firstID = entry.firstID, !entry.isPlaceholder {
                Divider()
                HStack(spacing: 8) {
                    Button(intent: completeIntent(firstID)) {
                        Label("Done", systemImage: "checkmark")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Complete \(entry.firstTitle ?? "reminder")")
                    Button(intent: snoozeIntent(firstID, .fifteenMinutes)) {
                        Text("15m")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button(intent: snoozeIntent(firstID, .oneHour)) {
                        Text("1h")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button(intent: snoozeIntent(firstID, .tomorrow)) {
                        Text("Tomorrow")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Text("Acts on: \(entry.firstTitle ?? "")")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding()
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "nudge://today"))
    }
}

struct NudgeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NudgeTodayWidget", provider: NudgeProvider()) { entry in
            NudgeWidgetView(entry: entry)
        }
        .configurationDisplayName("Due Today")
        .description("Reminders due today, including overdue ones. Complete or snooze the top item right from the widget.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct NudgeWidgetBundle: WidgetBundle {
    var body: some Widget {
        NudgeWidget()
    }
}
