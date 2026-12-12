import SwiftUI

// MARK: - Eisenhower matrix view

public struct MatrixView: View {
    @EnvironmentObject private var store: ReminderStore
    @State private var editingReminder: Reminder?

    public init() {}

    public var body: some View {
        let grouped = EisenhowerMatrix.classify(store.data.reminders, now: Date(), calendar: Calendar.current)
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(MatrixQuadrant.allCases, id: \.self) { quadrant in
                    quadrantCard(quadrant, reminders: grouped[quadrant] ?? [])
                }
            }
            .padding()
        }
        .navigationTitle("Matrix")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editingReminder) { reminder in
            EditorView(store: store, reminder: reminder)
        }
    }

    private func quadrantCard(_ quadrant: MatrixQuadrant, reminders: [Reminder]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(quadrant.title).font(.headline)
                Spacer()
                Text("\(reminders.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            Text(quadrant.subtitle).font(.caption).foregroundStyle(.secondary)
            if reminders.isEmpty {
                Text("Nothing here.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(reminders.prefix(8)) { reminder in
                    HStack(spacing: 8) {
                        Button { store.toggleComplete(id: reminder.id) } label: {
                            Image(systemName: "circle").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Complete \(reminder.title)")
                        Button { editingReminder = reminder } label: {
                            Text(reminder.title).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        if let due = reminder.dueDate {
                            Text(NudgeFormat.due(due, dateOnly: reminder.dueIsDateOnly))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if reminders.count > 8 {
                    Text("+\(reminders.count - 8) more — open the list to see all.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Day timeline (time-blocking)

public struct TimelineView: View {
    @EnvironmentObject private var store: ReminderStore
    @State private var day: Date = Calendar.current.startOfDay(for: Date())
    @State private var selectedReminderID: UUID?
    @State private var editingReminder: Reminder?

    public init() {}

    private var slots: [TimelineSlot] {
        DayTimeline.slots(reminders: store.data.reminders, events: store.calendarEvents,
                          day: day, calendar: Calendar.current)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                DatePicker("Day", selection: $day, displayedComponents: [.date])
                Spacer()
                Button { moveSelected(byHours: -1) } label: { Image(systemName: "arrow.left") }
                    .disabled(selectedReminderID == nil)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help("Move selected reminder one hour earlier")
                    .accessibilityLabel("Move selected reminder one hour earlier")
                Button { moveSelected(byHours: 1) } label: { Image(systemName: "arrow.right") }
                    .disabled(selectedReminderID == nil)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help("Move selected reminder one hour later")
                    .accessibilityLabel("Move selected reminder one hour later")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<24, id: \.self) { hour in
                        hourRow(hour)
                    }
                }
                .padding(.vertical, 8)
            }
            Divider()
            footer
        }
        .navigationTitle("Day timeline")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editingReminder) { reminder in
            EditorView(store: store, reminder: reminder)
        }
    }

    private var footer: some View {
        let total = DayTimeline.totalPlannedMinutes(reminders: store.data.reminders, day: day, calendar: Calendar.current)
        let overlapCount = slots.filter(\.overlaps).count
        return HStack {
            Label("\(total / 60)h \(total % 60)m planned today", systemImage: "timer")
            Spacer()
            if overlapCount > 0 {
                Label("\(overlapCount) overlapping", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func hourRow(_ hour: Int) -> some View {
        let hourSlots = slots.filter { Calendar.current.component(.hour, from: $0.start) == hour }
        return HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d:00", hour))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                if hourSlots.isEmpty {
                    Text("—").foregroundStyle(Color.secondary.opacity(0.4)).font(.caption)
                } else {
                    ForEach(Array(hourSlots.enumerated()), id: \.offset) { _, slot in
                        slotRow(slot)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .dropDestination(for: String.self, action: { dropped, _ in
            guard let idString = dropped.first, let uuid = UUID(uuidString: idString),
                  let reminder = store.data.reminders.first(where: { $0.id == uuid }) else { return false }
            reschedule(reminder, toHour: hour)
            return true
        }, isTargeted: { _ in })
        .accessibilityLabel("Hour \(hour). Drop a reminder here to schedule it at this hour.")
    }

    @ViewBuilder
    private func slotRow(_ slot: TimelineSlot) -> some View {
        let isSelected = slot.reminderId != nil && slot.reminderId == selectedReminderID
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3)
                .fill(slot.isCalendarEvent ? Color.blue.opacity(0.55) : (slot.overlaps ? Color.orange : Color.green.opacity(0.7)))
                .frame(width: 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(slot.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text("\(NudgeFormat.due(slot.start, dateOnly: false)) · \(slot.estimatedMinutes)m\(slot.isCalendarEvent ? " · Calendar" : "")\(slot.overlaps ? " · Overlaps" : "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if slot.isCalendarEvent {
                Image(systemName: "calendar").foregroundStyle(.secondary).font(.caption)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture {
            if let id = slot.reminderId {
                selectedReminderID = id
                if let reminder = store.data.reminders.first(where: { $0.id == id }) {
                    editingReminder = reminder
                }
            }
        }
        .draggable(slot.reminderId?.uuidString ?? "")
        .accessibilityLabel(slot.title)
        .accessibilityValue("\(slot.isCalendarEvent ? "Calendar event" : "Reminder"), \(slot.estimatedMinutes) minutes\(slot.overlaps ? ", overlapping" : "")")
    }

    private func reschedule(_ reminder: Reminder, toHour hour: Int) {
        var updated = reminder
        let dayStart = Calendar.current.startOfDay(for: day)
        if let newDate = Calendar.current.date(bySettingHour: hour,
                                               minute: Calendar.current.component(.minute, from: reminder.dueDate ?? dayStart),
                                               second: 0, of: dayStart) {
            updated.dueDate = newDate
            updated.updatedAt = Date()
            store.upsert(updated)
        }
    }

    private func moveSelected(byHours delta: Int) {
        guard let selectedReminderID,
              var reminder = store.data.reminders.first(where: { $0.id == selectedReminderID }),
              let due = reminder.dueDate,
              let newDate = Calendar.current.date(byAdding: .hour, value: delta, to: due) else { return }
        reminder.dueDate = newDate
        reminder.updatedAt = Date()
        store.upsert(reminder)
    }
}

// MARK: - Templates sheet

public struct TemplatesView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var targetListId: UUID?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Add to list", selection: Binding(
                        get: { targetListId ?? store.data.inboxList.id },
                        set: { targetListId = $0 })) {
                        ForEach(store.data.lists.filter { $0.isSmart == nil }, id: \.id) { list in
                            Text(list.name).tag(list.id)
                        }
                    }
                }
                Section("Templates") {
                    ForEach(store.data.templates) { template in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name).font(.subheadline.weight(.medium))
                                Text(template.subtaskTitles.isEmpty ? template.title : "\(template.title) · \(template.subtaskTitles.count) subtasks")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply") {
                                store.applyTemplate(template, listId: targetListId ?? store.data.inboxList.id)
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button(role: .destructive) { store.deleteTemplate(id: template.id) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Text("Save any reminder as a template from its row menu (⋯ → Save as Template). Seeded examples: Packing, Weekly review.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("Templates")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .frame(minWidth: 380, minHeight: 380)
    }
}

// MARK: - New saved-filter (query list) sheet

public struct NewQueryListView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var query = ""

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Urgent work)", text: $name)
                TextField("Query (e.g. today p1 #work)", text: $query)
                Text("Terms: today · overdue · flagged · p1/p2/p3 · #tag · list:Name · next 7 days · nodate — space-separated terms are ANDed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("New Saved Filter")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmedName.isEmpty, !trimmedQuery.isEmpty else { return }
                        store.addQueryList(name: trimmedName, query: trimmedQuery)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 360, minHeight: 240)
    }
}
