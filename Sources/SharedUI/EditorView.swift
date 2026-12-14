import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Create/edit sheet for a reminder. Shared UI on both platforms; the
/// location field is the one deliberate difference (iOS place search vs.
/// macOS disabled-with-reason).
public struct EditorView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    public var existingID: UUID?
    public var defaultListId: UUID

    @State private var draft: Reminder
    @State private var tagsText: String
    @State private var newSubtaskTitle = ""
    @State private var placeQuery = ""
    @State private var placeResults: [PlaceResult] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showingFileImporter = false
    @State private var attachmentError: String?
    @State private var addedAttachmentIDs: Set<UUID> = []
    @State private var showEndDate: Bool
    #if os(iOS)
    @StateObject private var locationService = LocationService()
    #endif

    public init(store: ReminderStore, reminder: Reminder?, defaultListId: UUID = UUID()) {
        self.existingID = reminder?.id
        let fallbackList = reminder?.listId ?? defaultListId
        let initial = reminder ?? Reminder(title: "", listId: fallbackList)
        self.defaultListId = fallbackList
        _draft = State(initialValue: initial)
        _tagsText = State(initialValue: initial.tags.joined(separator: ", "))
        _showEndDate = State(initialValue: initial.recurrence.endDate != nil)
    }

    private var customLists: [ReminderList] {
        store.data.lists.filter { $0.isSmart == nil }.sorted { $0.name < $1.name }
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                        .font(.headline)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section("List") {
                    Picker("List", selection: $draft.listId) {
                        ForEach(customLists) { list in
                            Text(list.name).tag(list.id)
                        }
                    }
                    if store.data.settings.sectionsEnabled {
                        let sections = store.data.sections.filter { $0.listId == draft.listId }.sorted { $0.sortOrder < $1.sortOrder }
                        if !sections.isEmpty {
                            Picker("Section", selection: sectionBinding) {
                                Text("No section").tag(UUID?.none)
                                ForEach(sections) { section in
                                    Text(section.name).tag(UUID?.some(section.id))
                                }
                            }
                        }
                    }
                }
                Section("Due") {
                    Toggle("Has due date", isOn: Binding(
                        get: { draft.dueDate != nil },
                        set: { draft.dueDate = $0 ? (draft.dueDate ?? Date()) : nil }))
                    if draft.dueDate != nil {
                        Toggle("Date only (no time)", isOn: $draft.dueIsDateOnly)
                        DatePicker(draft.dueIsDateOnly ? "Date" : "Date & time",
                                   selection: dueBinding,
                                   displayedComponents: draft.dueIsDateOnly ? [.date] : [.date, .hourAndMinute])
                    }
                }
                Section("Repeat") {
                    Picker("Repeat", selection: $draft.recurrence.kind) {
                        Text("Never").tag(RecurrenceKind.none)
                        Text("Daily").tag(RecurrenceKind.daily)
                        Text("Weekly").tag(RecurrenceKind.weekly)
                        Text("Monthly").tag(RecurrenceKind.monthly)
                        Text("Yearly").tag(RecurrenceKind.yearly)
                        Text("Custom").tag(RecurrenceKind.custom)
                    }
                    if draft.recurrence.kind != .none {
                        if draft.recurrence.kind == .custom {
                            Picker("Every", selection: $draft.recurrence.customUnit) {
                                ForEach(CustomUnit.allCases, id: \.self) { unit in
                                    Text(unit.rawValue.capitalized).tag(unit)
                                }
                            }
                            Stepper("Every \(draft.recurrence.interval)", value: $draft.recurrence.interval, in: 1...365)
                        } else if draft.recurrence.kind != .daily {
                            Stepper("Every \(draft.recurrence.interval)", value: $draft.recurrence.interval, in: 1...52)
                        }
                        if draft.recurrence.kind == .weekly {
                            weekdayToggles
                        }
                        Toggle("Ends on", isOn: $showEndDate)
                            .onChange(of: showEndDate) { _, on in
                                if !on { draft.recurrence.endDate = nil }
                                else if draft.recurrence.endDate == nil { draft.recurrence.endDate = draft.dueDate }
                            }
                        if showEndDate {
                            DatePicker("End date", selection: endDateBinding, displayedComponents: [.date])
                        }
                        Text(draft.recurrence.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Options") {
                    Picker("Priority", selection: $draft.priority) {
                        ForEach(Priority.allCases, id: \.self) { priority in
                            Text(priority.label).tag(priority)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Flagged", isOn: $draft.flagged)
                    TextField("Tags (comma-separated, e.g. work, errands)", text: $tagsText)
                    Picker("Estimate", selection: estimateBinding) {
                        Text("No estimate").tag(0)
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    if store.data.settings.nagEnabled {
                        Picker("Nag me until done", selection: nagBinding) {
                            Text("Off").tag(0)
                            ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                                Text("Every \(minutes) min").tag(minutes)
                            }
                        }
                        Text("Nag mode repeats the notification every few minutes (up to 10 times) until you complete the reminder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if store.data.settings.myDayEnabled {
                        Toggle("Pin to My Day", isOn: $draft.isPinnedToday)
                    }
                    if store.data.settings.streaksEnabled, draft.recurrence.isRepeating {
                        streakRow
                    }
                }
                if store.data.settings.attachmentsEnabled {
                    attachmentsSection
                }
                Section("Subtasks") {
                    ForEach($draft.subtasks) { $subtask in
                        HStack {
                            Toggle("", isOn: $subtask.isCompleted).labelsHidden()
                            TextField("Subtask", text: $subtask.title)
                            Button(role: .destructive) {
                                draft.subtasks.removeAll { $0.id == subtask.id }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("New subtask", text: $newSubtaskTitle)
                            .onSubmit { addSubtask() }
                        Button("Add") { addSubtask() }
                            .disabled(newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                locationSection
                if existingID != nil {
                    Section {
                        if draft.isSnoozed(at: Date()), let snoozed = draft.snoozedUntil {
                            LabeledContent("Snoozed until", value: NudgeFormat.snoozedUntil(snoozed))
                            Button("Unsnooze") { draft.snoozedUntil = nil }
                        }
                        Button("Delete Reminder", role: .destructive) {
                            if let existingID { store.deleteReminder(id: existingID) }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existingID == nil ? "New Reminder" : "Edit Reminder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cleanupAddedAttachments(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
        }
        .frame(minWidth: 420, minHeight: 520)
    }

    private var dueBinding: Binding<Date> {
        Binding(get: { draft.dueDate ?? Date() }, set: { draft.dueDate = $0 })
    }
    private var endDateBinding: Binding<Date> {
        Binding(get: { draft.recurrence.endDate ?? draft.dueDate ?? Date() },
                set: { draft.recurrence.endDate = $0 })
    }

    private var weekdayToggles: some View {
        let labels: [(Int, String)] = [(1, "Sun"), (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat")]
        return VStack(alignment: .leading, spacing: 6) {
            Text("On days").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(labels, id: \.0) { weekday, label in
                    Toggle(label, isOn: weekdayBinding(weekday))
                        .toggleStyle(.button)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    private func weekdayBinding(_ weekday: Int) -> Binding<Bool> {
        Binding(get: { draft.recurrence.weekdays.contains(weekday) },
                set: { on in
                    if on {
                        if !draft.recurrence.weekdays.contains(weekday) { draft.recurrence.weekdays.append(weekday) }
                    } else {
                        draft.recurrence.weekdays.removeAll { $0 == weekday }
                    }
                })
    }

    @ViewBuilder
    private var locationSection: some View {
        #if os(iOS)
        Section("Location") {
            if let trigger = draft.locationTrigger {
                LabeledContent(trigger.name, value: trigger.onEntry ? "On arrival" : "On departure")
                Picker("Trigger", selection: $draft.locationTriggerOnEntry) {
                    Text("On arrival").tag(true)
                    Text("On departure").tag(false)
                }
                Button("Remove location", role: .destructive) { draft.locationTrigger = nil }
            } else {
                if locationService.authorizationStatus == .notDetermined {
                    Text("Nudge can remind you when you arrive at or leave a place. Location is only used for reminders you set yourself.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Allow location access") { locationService.requestWhenInUse() }
                }
                HStack {
                    TextField("Search places (e.g. Home, Office)", text: $placeQuery)
                        .onSubmit { Task { placeResults = await locationService.search(placeQuery) } }
                    Button("Search") { Task { placeResults = await locationService.search(placeQuery) } }
                        .disabled(placeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(placeResults) { place in
                    Button {
                        draft.locationTrigger = LocationTrigger(name: place.name, latitude: place.latitude, longitude: place.longitude)
                        placeResults = []
                        placeQuery = ""
                    } label: {
                        Label(place.name, systemImage: "mappin.and.ellipse")
                    }
                }
            }
        }
        #else
        Section("Location") {
            Text("Location reminders are available in the iPhone and iPad app. On Mac this field is disabled — a place set elsewhere is kept here, but it won't fire on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
            if let trigger = draft.locationTrigger {
                LabeledContent(trigger.name, value: trigger.onEntry ? "On arrival" : "On departure")
            }
        }
        #endif
    }

    private var sectionBinding: Binding<UUID?> {
        Binding(get: { draft.sectionId }, set: { draft.sectionId = $0 })
    }
    private var estimateBinding: Binding<Int> {
        Binding(get: { draft.estimatedMinutes ?? 0 },
                set: { draft.estimatedMinutes = $0 == 0 ? nil : $0 })
    }
    private var nagBinding: Binding<Int> {
        Binding(get: { draft.nagIntervalMinutes ?? 0 },
                set: { draft.nagIntervalMinutes = $0 == 0 ? nil : $0 })
    }

    private var streakRow: some View {
        let streak = RecurrenceStreaks.currentStreak(history: draft.completionHistory, now: Date(), calendar: Calendar.current)
        let dots = RecurrenceStreaks.lastSevenDots(history: draft.completionHistory, now: Date(), calendar: Calendar.current)
        return HStack(spacing: 8) {
            Label(streak > 0 ? "\(streak)-day streak" : "No streak yet", systemImage: "flame.fill")
                .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
            Spacer()
            HStack(spacing: 4) {
                ForEach(Array(dots.enumerated()), id: \.offset) { _, done in
                    Circle()
                        .fill(done ? Color.orange : Color.secondary.opacity(0.3))
                        .frame(width: 10, height: 10)
                }
            }
            .accessibilityLabel("Completed in \(dots.filter { $0 }.count) of the last 7 days")
            Text("last 7 days").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var attachmentsSection: some View {
        Section("Attachments") {
            ForEach(draft.attachments) { ref in
                HStack(spacing: 10) {
                    attachmentThumb(ref)
                    Text(ref.filename).font(.caption).lineLimit(1)
                    Spacer()
                    Button(role: .destructive) {
                        AttachmentStore.delete(ref: ref, baseDirectory: store.fileStore.directory)
                        draft.attachments.removeAll { $0.id == ref.id }
                        addedAttachmentIDs.remove(ref.id)
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove attachment")
                }
            }
            PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                Label("Add photo", systemImage: "photo.on.rectangle.angled")
            }
            .onChange(of: photoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        if data.count > CapturePolicy.maxAttachmentBytes {
                            attachmentError = "That photo is larger than 25 MB and was skipped."
                        } else if let ref = AttachmentStore.store(data: data, preferredName: "photo.jpg", isImage: true, baseDirectory: store.fileStore.directory) {
                            attachmentError = nil
                            draft.attachments.append(ref)
                            addedAttachmentIDs.insert(ref.id)
                        }
                    }
                    photoItem = nil
                }
            }
            Button { showingFileImporter = true } label: {
                Label("Attach a file", systemImage: "paperclip")
            }
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.data, .image, .pdf, .plainText], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        if let data = try? Data(contentsOf: url) {
                            if data.count > CapturePolicy.maxAttachmentBytes {
                                attachmentError = "Skipped \u{201C}\(url.lastPathComponent)\u{201D} — larger than 25 MB."
                                continue
                            }
                            if let ref = AttachmentStore.store(data: data, preferredName: url.lastPathComponent, isImage: false, baseDirectory: store.fileStore.directory) {
                                attachmentError = nil
                                draft.attachments.append(ref)
                                addedAttachmentIDs.insert(ref.id)
                            }
                        }
                    }
                }
            }
            if let attachmentError {
                Text(attachmentError).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func attachmentThumb(_ ref: AttachmentRef) -> some View {
        #if os(iOS)
        if ref.isImage, let image = AttachmentStore.thumbnail(for: ref, baseDirectory: store.fileStore.directory) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            Image(systemName: ref.isImage ? "photo" : "doc").frame(width: 44, height: 44)
        }
        #else
        if ref.isImage, let image = AttachmentStore.thumbnail(for: ref, baseDirectory: store.fileStore.directory) {
            Image(nsImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            Image(systemName: ref.isImage ? "photo" : "doc").frame(width: 44, height: 44)
        }
        #endif
    }

    private func cleanupAddedAttachments() {
        for ref in draft.attachments where addedAttachmentIDs.contains(ref.id) {
            AttachmentStore.delete(ref: ref, baseDirectory: store.fileStore.directory)
        }
    }

    private func addSubtask() {
        let title = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        draft.subtasks.append(Subtask(title: title))
        newSubtaskTitle = ""
    }

    private func save() {
        var result = draft
        result.title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.tags = tagsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
        result.subtasks = result.subtasks.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        result.updatedAt = Date()
        store.upsert(result)
        dismiss()
    }
}

#if os(iOS)
private extension Reminder {
    // Editor convenience: Picker over a Bool inside an optional trigger.
    var locationTriggerOnEntry: Bool {
        get { locationTrigger?.onEntry ?? true }
        set {
            guard var trigger = locationTrigger else { return }
            trigger.onEntry = newValue
            locationTrigger = trigger
        }
    }
}
#endif
