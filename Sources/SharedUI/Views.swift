import SwiftUI
#if os(iOS)
import UIKit
#endif

public enum ListSelection: Hashable {
    case smart(SmartListKind)
    case custom(UUID)
    case matrix
    case timeline
    case myDay
    case query(UUID)
}

public func nudgeColor(for name: String) -> Color {
    switch name {
    case "red": return .red
    case "orange": return .orange
    case "yellow": return .yellow
    case "green": return .green
    case "mint": return .mint
    case "teal": return .teal
    case "blue": return .blue
    case "purple": return .purple
    case "pink": return .pink
    case "brown": return .brown
    case "gray": return .gray
    default: return .blue
    }
}

public enum NudgeFormat {
    public static func due(_ date: Date, dateOnly: Bool) -> String {
        if dateOnly {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
    public static func snoozedUntil(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }
}

public struct RootView: View {
    @EnvironmentObject private var store: ReminderStore
    @State private var selection: ListSelection? = .smart(.today)
    @State private var showingSettings = false
    @State private var newListName = ""
    @State private var showingNewList = false
    @State private var showingNewFilter = false
    @State private var showingTemplates = false

    public init() {}

    public var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(store: store)
        }
        .sheet(isPresented: $showingNewFilter) {
            NewQueryListView()
        }
        .sheet(isPresented: $showingTemplates) {
            TemplatesView()
        }
        .task {
            store.reloadFromDiskAndRefresh()
        }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Smart Lists") {
                ForEach(SmartListKind.allCases, id: \.self) { kind in
                    NavigationLink(value: ListSelection.smart(kind)) {
                        Label {
                            HStack {
                                Text(kind.title)
                                Spacer()
                                Text("\(count(for: kind))")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        } icon: {
                            Image(systemName: kind.symbol)
                                .foregroundStyle(nudgeColor(for: smartColor(kind)))
                        }
                    }
                    .tag(ListSelection.smart(kind))
                }
            }
            if store.data.settings.matrixEnabled || store.data.settings.timelineEnabled || store.data.settings.myDayEnabled {
                Section("Views") {
                    if store.data.settings.myDayEnabled {
                        NavigationLink(value: ListSelection.myDay) {
                            Label("My Day", systemImage: "sun.max.fill").foregroundStyle(nudgeColor(for: "yellow"))
                        }
                        .tag(ListSelection.myDay)
                    }
                    if store.data.settings.timelineEnabled {
                        NavigationLink(value: ListSelection.timeline) {
                            Label("Day timeline", systemImage: "clock.badge.checkmark").foregroundStyle(nudgeColor(for: "green"))
                        }
                        .tag(ListSelection.timeline)
                    }
                    if store.data.settings.matrixEnabled {
                        NavigationLink(value: ListSelection.matrix) {
                            Label("Matrix", systemImage: "square.grid.2x2").foregroundStyle(nudgeColor(for: "purple"))
                        }
                        .tag(ListSelection.matrix)
                    }
                    if store.data.settings.templatesEnabled {
                        Button { showingTemplates = true } label: {
                            Label("Templates", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
            Section("My Lists") {
                ForEach(sortedCustomLists) { list in
                    NavigationLink(value: ListSelection.custom(list.id)) {
                        Label(list.name, systemImage: list.symbol)
                            .foregroundStyle(nudgeColor(for: list.colorName))
                    }
                    .tag(ListSelection.custom(list.id))
                }
                Button {
                    showingNewList = true
                } label: {
                    Label("New List", systemImage: "plus.circle")
                }
            }
            if !store.data.queryLists.isEmpty {
                Section("Saved filters") {
                    ForEach(store.data.queryLists.sorted(by: { $0.sortOrder < $1.sortOrder })) { saved in
                        NavigationLink(value: ListSelection.query(saved.id)) {
                            Label(saved.name, systemImage: "line.3.horizontal.decrease.circle")
                                .foregroundStyle(nudgeColor(for: "teal"))
                            Text(saved.query).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(ListSelection.query(saved.id))
                    }
                }
            }
            Section {
                Button { showingNewFilter = true } label: {
                    Label("New Saved Filter", systemImage: "plus.circle")
                }
                Button {
                    showingSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .navigationTitle("Nudge")
        .alert("New List", isPresented: $showingNewList) {
            TextField("Name", text: $newListName)
            Button("Cancel", role: .cancel) { newListName = "" }
            Button("Create") {
                let name = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    let list = store.addList(name: name, colorName: "blue", symbol: "list.bullet")
                    selection = .custom(list.id)
                }
                newListName = ""
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .smart(.today) {
        case .matrix:
            MatrixView()
        case .timeline:
            TimelineView()
        case .myDay:
            ReminderListView(selection: .myDay)
        case .query(let id):
            if let saved = store.data.queryLists.first(where: { $0.id == id }) {
                ReminderListView(selection: .query(saved.id), queryList: saved)
            } else {
                ContentUnavailableView("Filter not found", systemImage: "line.3.horizontal.decrease.circle", description: Text("This saved filter was deleted."))
            }
        case .smart(let kind):
            ReminderListView(selection: .smart(kind))
        case .custom(let id):
            if let list = store.data.lists.first(where: { $0.id == id }) {
                ReminderListView(selection: .custom(list.id), list: list)
            } else {
                ContentUnavailableView("List not found", systemImage: "tray", description: Text("This list was deleted. Its reminders moved to Inbox."))
            }
        }
    }

    private var sortedCustomLists: [ReminderList] {
        store.data.lists.filter { $0.isSmart == nil && !$0.isInbox }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private func smartColor(_ kind: SmartListKind) -> String {
        switch kind {
        case .today: return "red"
        case .scheduled: return "orange"
        case .flagged: return "yellow"
        case .all: return "gray"
        case .completed: return "green"
        }
    }

    private func count(for kind: SmartListKind) -> Int {
        SmartLists.filter(kind, reminders: store.data.reminders, now: Date(), calendar: Calendar.current).count
    }
}

public struct ReminderListView: View {
    @EnvironmentObject private var store: ReminderStore
    public var selection: ListSelection
    public var list: ReminderList?
    public var queryList: UserSmartList?

    @State private var searchText = ""
    @State private var sort: ReminderSort = .dueDate
    @State private var quickAddText = ""
    @State private var editingReminder: Reminder?
    @State private var showingNewEditor = false
    @State private var snoozeTarget: Reminder?
    @State private var focusTarget: Reminder?
    @State private var templateTarget: Reminder?
    @State private var templateName = ""
    @State private var isRenamingList = false
    @State private var renameText = ""
    @State private var confirmingDeleteList = false
    @State private var collapsedSections: Set<UUID> = []
    @State private var showingNewSection = false
    @State private var newSectionName = ""
    @State private var editingSection: ReminderSection?
    @State private var sectionRenameText = ""
    @State private var placeholderIndex = 0
    @StateObject private var voice = VoiceCapture()

    private let quickAddExamples = [
        "Call mom tomorrow 9am",
        "Water plants every Monday",
        "Submit report next Friday !1 #work",
        "Dentist next Tuesday 9:30am",
    ]

    public init(selection: ListSelection, list: ReminderList? = nil, queryList: UserSmartList? = nil) {
        self.selection = selection
        self.list = list
        self.queryList = queryList
    }

    private var title: String {
        switch selection {
        case .smart(let kind): return kind.title
        case .custom: return list?.name ?? "List"
        case .matrix: return "Matrix"
        case .timeline: return "Day timeline"
        case .myDay: return "My Day"
        case .query: return queryList?.name ?? "Filter"
        }
    }

    private var defaultListId: UUID {
        switch selection {
        case .custom(let id): return id
        default: return store.data.inboxList.id
        }
    }

    private var visibleReminders: [Reminder] {
        let now = Date()
        let base: [Reminder]
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = SmartLists.search(searchText, in: store.data.reminders)
        } else {
            switch selection {
            case .smart(let kind): base = SmartLists.filter(kind, reminders: store.data.reminders, now: now, calendar: Calendar.current)
            case .custom(let id): base = SmartLists.reminders(inList: id, reminders: store.data.reminders, now: now)
            case .myDay: base = SmartLists.sortByDue(store.data.reminders.filter { $0.isPinnedToday && !$0.isCompleted })
            case .query:
                if let queryList {
                    base = QueryLists.evaluate(queryList.query, reminders: store.data.reminders, lists: store.data.lists, now: now, calendar: Calendar.current)
                } else { base = [] }
            case .matrix, .timeline: base = []
            }
        }
        return SmartLists.sorted(base, by: sort)
    }

    private var showDerived: Bool {
        if !searchText.isEmpty { return false }
        if case .smart(.completed) = selection { return false }
        if case .smart = selection { return !store.derived.isEmpty && store.data.settings.calendarDerivedEnabled }
        return false
    }

    private var listSections: [ReminderSection] {
        guard case .custom(let id) = selection, store.data.settings.sectionsEnabled else { return [] }
        return store.data.sections.filter { $0.listId == id }.sorted { $0.sortOrder < $1.sortOrder }
    }

    public var body: some View {
        VStack(spacing: 0) {
            quickAdd
            Divider()
            content
        }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "Search reminders")
        .toolbar { toolbarContent }
        .sheet(item: $editingReminder) { reminder in
            EditorView(store: store, reminder: reminder)
        }
        .sheet(isPresented: $showingNewEditor) {
            EditorView(store: store, reminder: nil, defaultListId: defaultListId)
        }
        .sheet(item: $snoozeTarget) { reminder in
            SnoozeSheetView(store: store, reminder: reminder)
        }
        .sheet(item: $focusTarget) { reminder in
            NavigationStack {
                FocusTimerView(reminder: reminder)
            }
        }
        .alert("Save as Template", isPresented: Binding(
            get: { templateTarget != nil },
            set: { if !$0 { templateTarget = nil } })) {
            TextField("Template name", text: $templateName)
            Button("Cancel", role: .cancel) { templateTarget = nil }
            Button("Save") {
                if let templateTarget, !templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.saveAsTemplate(reminderId: templateTarget.id, name: templateName)
                }
                templateName = ""
                templateTarget = nil
            }
        }
        .alert("New Section", isPresented: $showingNewSection) {
            TextField("Section name", text: $newSectionName)
            Button("Cancel", role: .cancel) { newSectionName = "" }
            Button("Create") {
                if case .custom(let id) = selection,
                   !newSectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.addSection(listId: id, name: newSectionName)
                }
                newSectionName = ""
            }
        }
        .alert("Rename Section", isPresented: Binding(
            get: { editingSection != nil },
            set: { if !$0 { editingSection = nil } })) {
            TextField("Section name", text: $sectionRenameText)
            Button("Cancel", role: .cancel) { editingSection = nil }
            Button("Save") {
                if let editingSection, !sectionRenameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.renameSection(id: editingSection.id, name: sectionRenameText)
                }
                editingSection = nil
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                placeholderIndex = (placeholderIndex + 1) % quickAddExamples.count
            }
        }
        .onChange(of: store.pendingCustomSnoozeID) { _, pending in
            guard let pending, let reminder = store.data.reminders.first(where: { $0.id == pending }) else { return }
            snoozeTarget = reminder
            store.pendingCustomSnoozeID = nil
        }
        .alert("Rename List", isPresented: $isRenamingList) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let list, !renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.renameList(id: list.id, name: renameText)
                }
            }
        }
        .alert("Delete List?", isPresented: $confirmingDeleteList) {
            Button("Cancel", role: .cancel) {}
            Button("Delete List", role: .destructive) {
                if let list { store.deleteList(id: list.id) }
            }
        } message: {
            Text("Reminders in this list move to Inbox. They are not deleted.")
        }
    }

    @ViewBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(ReminderSort.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }
                if let list, !list.isInbox {
                    Divider()
                    if store.data.settings.sectionsEnabled {
                        Button("Add Section") { showingNewSection = true }
                    }
                    Button("Rename List") { renameText = list.name; isRenamingList = true }
                    Button("Delete List", role: .destructive) { confirmingDeleteList = true }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            Button {
                guard let selected = store.selectedReminderID else { return }
                store.requestCustomSnooze(for: selected)
            } label: {
                Label("Snooze…", systemImage: "clock")
            }
            .disabled(store.selectedReminderID == nil)
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .help("Snooze the selected reminder (⌘⇧S)")
            Button {
                showingNewEditor = true
            } label: {
                Label("New Reminder", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command])
            .help("New reminder (⌘N)")
        }
    }

    private var quickAdd: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
                TextField("", text: $quickAddText, prompt: Text(quickAddExamples[placeholderIndex % quickAddExamples.count]))
                    .onSubmit { submitQuickAdd() }
                    .submitLabel(.done)
                    .accessibilityLabel("Quick add a reminder")
                if store.data.settings.voiceEnabled {
                    Button {
                        Task { await voice.toggle { quickAddText = $0 } }
                    } label: {
                        Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                            .foregroundStyle(voice.isRecording ? Color.red : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(voice.isRecording ? "Stop voice recording" : "Dictate a reminder")
                    .help("Dictate — the words go through the same quick-add parser")
                }
            }
            if let voiceStatus = voice.statusText, store.data.settings.voiceEnabled {
                Text(voiceStatus).font(.caption).foregroundStyle(.secondary)
            }
            Text("Try \u{201C}Water plants every Monday\u{201D} or \u{201C}Submit report next Friday !1 #work\u{201D} — times like 9am, 17:30, noon work too.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func submitQuickAdd() {
        let text = quickAddText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let parsed = NLParser.parse(text, now: Date(), calendar: Calendar.current)
        if store.addParsed(parsed, listId: defaultListId) != nil {
            quickAddText = ""
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        }
    }

    @ViewBuilder
    private var content: some View {
        if visibleReminders.isEmpty && !showDerived {
            ContentUnavailableView {
                Label(searchText.isEmpty ? "Nothing here" : "No matches", systemImage: "tray")
            } description: {
                Text(emptyMessage)
            }
        } else {
            List {
                if showDerived {
                    Section("From your calendar") {
                        ForEach(store.derived) { item in
                            derivedRow(item)
                        }
                    }
                }
                if !listSections.isEmpty {
                    ForEach(listSections) { section in
                        let sectionReminders = visibleReminders.filter { $0.sectionId == section.id }
                        DisclosureGroup(isExpanded: sectionsExpandedBinding(section.id)) {
                            rowList(sectionReminders)
                        } label: {
                            HStack {
                                Text(section.name).font(.subheadline.weight(.semibold))
                                Text("\(sectionReminders.count)").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    Button("Rename Section") { sectionRenameText = section.name; editingSection = section }
                                    Button("Delete Section", role: .destructive) { store.deleteSection(id: section.id) }
                                } label: {
                                    Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    let unsectioned = visibleReminders.filter { $0.sectionId == nil }
                    if !unsectioned.isEmpty {
                        Section("No section") { rowList(unsectioned) }
                    }
                } else {
                    Section { rowList(visibleReminders) }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
        }
    }

    private var emptyMessage: String {
        if !searchText.isEmpty { return "Nothing matches \u{201C}\(searchText)\u{201D}." }
        switch selection {
        case .myDay: return "Pin a reminder to My Day from its row menu — swipe right for snooze chips, or tap the circle to complete."
        case .query: return "No reminders match this filter right now. Try \u{201C}next 7 days\u{201D} in the query."
        case .smart(.today): return "Nothing due today. Add one above — \u{201C}Call mom tomorrow 9am\u{201D} just works."
        case .smart(.flagged): return "Flag a reminder from its row menu and it lands here."
        case .smart(.completed): return "Completed reminders gather here. Tap the circle on any row to finish one."
        default: return "Add a reminder above, share something to Nudge, or say \u{201C}Add reminder in Nudge\u{201D} to Siri."
        }
    }

    @ViewBuilder
    private func rowList(_ reminders: [Reminder]) -> some View {
        ForEach(reminders) { reminder in
            ReminderRowView(reminder: reminder,
                            onEdit: { editingReminder = $0 },
                            onSnoozeCustom: { snoozeTarget = $0 },
                            onFocus: { focusTarget = $0 },
                            onSaveTemplate: { templateTarget = $0; templateName = $0.title })
        }
    }

    private func sectionsExpandedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !collapsedSections.contains(id) },
                set: { expanded in
                    if expanded { collapsedSections.remove(id) } else { collapsedSections.insert(id) }
                })
    }

    private func derivedRow(_ item: DerivedReminder) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind == .flight ? "airplane" : "calendar.badge.clock")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium))
                Text("\(item.body) (\(NudgeFormat.due(item.fireDate, dateOnly: false)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done") { store.completeDerived(item) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

public struct ReminderRowView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSparkle = false
    public var reminder: Reminder
    public var onEdit: (Reminder) -> Void
    public var onSnoozeCustom: (Reminder) -> Void
    public var onFocus: (Reminder) -> Void
    public var onSaveTemplate: (Reminder) -> Void

    public init(reminder: Reminder, onEdit: @escaping (Reminder) -> Void, onSnoozeCustom: @escaping (Reminder) -> Void,
                onFocus: @escaping (Reminder) -> Void = { _ in }, onSaveTemplate: @escaping (Reminder) -> Void = { _ in }) {
        self.reminder = reminder
        self.onEdit = onEdit
        self.onSnoozeCustom = onSnoozeCustom
        self.onFocus = onFocus
        self.onSaveTemplate = onSaveTemplate
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                store.selectedReminderID = reminder.id
                let wasCompleted = reminder.isCompleted
                store.toggleComplete(id: reminder.id)
                if !wasCompleted, !reduceMotion {
                    showSparkle = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { showSparkle = false }
                }
            } label: {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(reminder.isCompleted ? Color.green : Color.secondary)
                    .symbolEffect(.bounce, value: reminder.isCompleted)
            }
            .buttonStyle(.plain)
            .help(reminder.isCompleted ? "Mark incomplete" : "Complete")
            .accessibilityLabel(reminder.isCompleted ? "Mark \(reminder.title) incomplete" : "Complete \(reminder.title)")
            Button {
                store.selectedReminderID = reminder.id
                onEdit(reminder)
            } label: {
                rowText
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if reminder.flagged {
                Image(systemName: "flag.fill").foregroundStyle(.orange).font(.caption)
            }
            if reminder.priority != .none {
                Text("!")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(priorityColor)
            }
        }
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if showSparkle {
                Image(systemName: "sparkles")
                    .foregroundStyle(.orange)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45), value: showSparkle)
        .onTapGesture { store.selectedReminderID = reminder.id }
        #if os(iOS)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button { store.snooze(id: reminder.id, preset: .fifteenMinutes) } label: { Label("15m", systemImage: "clock") }
                .tint(.orange)
            Button { store.snooze(id: reminder.id, preset: .oneHour) } label: { Label("1h", systemImage: "clock.fill") }
                .tint(.orange)
            Button { onSnoozeCustom(reminder) } label: { Label("Custom…", systemImage: "slider.horizontal.3") }
                .tint(.purple)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { store.deleteReminder(id: reminder.id) } label: { Label("Delete", systemImage: "trash") }
            Button { onSnoozeCustom(reminder) } label: { Label("Snooze…", systemImage: "clock") }
                .tint(.orange)
            Button { store.toggleComplete(id: reminder.id) } label: {
                Label(reminder.isCompleted ? "Reopen" : "Complete", systemImage: reminder.isCompleted ? "arrow.uturn.backward" : "checkmark")
            }.tint(.green)
        }
        #endif
        .contextMenu {
            Button(reminder.isCompleted ? "Mark Incomplete" : "Complete") { store.toggleComplete(id: reminder.id) }
            Menu("Snooze") {
                ForEach(SnoozePreset.allCases, id: \.self) { preset in
                    Button(preset.label) { store.snooze(id: reminder.id, preset: preset) }
                }
                Button("Custom…") { onSnoozeCustom(reminder) }
            }
            if reminder.snoozedUntil != nil {
                Button("Unsnooze") { store.unsnooze(id: reminder.id) }
            }
            Button { store.toggleFlag(id: reminder.id) } label: {
                Label(reminder.flagged ? "Unflag" : "Flag", systemImage: "flag")
            }
            if store.data.settings.myDayEnabled {
                Button { store.setPinnedToday(id: reminder.id, pinned: !reminder.isPinnedToday) } label: {
                    Label(reminder.isPinnedToday ? "Remove from My Day" : "Pin to My Day", systemImage: "sun.max")
                }
            }
            if store.data.settings.focusTimerEnabled {
                Button { onFocus(reminder) } label: {
                    Label("Focus 25 min", systemImage: "timer")
                }
            }
            if store.data.settings.templatesEnabled {
                Button { onSaveTemplate(reminder) } label: {
                    Label("Save as Template", systemImage: "doc.on.doc")
                }
            }
            Divider()
            Button("Edit…") { onEdit(reminder) }
            Button("Delete", role: .destructive) { store.deleteReminder(id: reminder.id) }
        }
    }

    private var priorityColor: Color {
        switch reminder.priority {
        case .high: return .red
        case .medium: return .orange
        case .low: return .blue
        case .none: return .secondary
        }
    }

    @ViewBuilder
    private var rowText: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reminder.title)
                .font(.body)
                .strikethrough(reminder.isCompleted)
                .foregroundStyle(reminder.isCompleted ? Color.secondary : Color.primary)
            if reminder.isSnoozed(at: Date()), let snoozed = reminder.snoozedUntil {
                HStack(spacing: 6) {
                    Label("Snoozed until \(NudgeFormat.snoozedUntil(snoozed))", systemImage: "clock")
                        .foregroundStyle(.orange)
                    Button("Unsnooze") { store.unsnooze(id: reminder.id) }
                        .font(.caption.weight(.semibold))
                }
                .font(.caption)
            } else if let due = reminder.dueDate {
                Label(NudgeFormat.due(due, dateOnly: reminder.dueIsDateOnly), systemImage: "calendar")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let completedAt = reminder.completedAt {
                Label("Completed \(NudgeFormat.due(completedAt, dateOnly: false))", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let meta = metaLine
            if !meta.isEmpty {
                Text(meta).font(.caption).foregroundStyle(.secondary)
            }
            if !reminder.notes.isEmpty {
                Text(reminder.notes).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if !reminder.subtasks.isEmpty {
                let done = reminder.subtasks.filter(\.isCompleted).count
                Label("\(done)/\(reminder.subtasks.count) subtasks", systemImage: "checklist")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var metaLine: String {
        var parts: [String] = []
        if reminder.recurrence.isRepeating { parts.append(reminder.recurrence.summary) }
        if !reminder.tags.isEmpty { parts.append(reminder.tags.map { "#\($0)" }.joined(separator: " ")) }
        if let place = reminder.locationTrigger?.name { parts.append(place) }
        if let estimate = reminder.estimatedMinutes { parts.append("\(estimate)m") }
        if reminder.isPinnedToday { parts.append("My Day") }
        if !reminder.attachments.isEmpty { parts.append("\(reminder.attachments.count) attachment\(reminder.attachments.count == 1 ? "" : "s")") }
        if store.data.settings.streaksEnabled, reminder.recurrence.isRepeating {
            let streak = RecurrenceStreaks.currentStreak(history: reminder.completionHistory, now: Date(), calendar: Calendar.current)
            if streak >= 2 { parts.append("🔥 \(streak)-day streak") }
        }
        if reminder.completionCount > 0 { parts.append("Completed \(reminder.completionCount)×") }
        return parts.joined(separator: " · ")
    }
}
