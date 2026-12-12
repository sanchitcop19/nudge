import SwiftUI

/// Custom snooze sheet shared by iOS and macOS. Amount x unit with quick
/// chips and a live preview computed from an injected clock (`now`), so the
/// preview never depends on when tests render it. Minutes/hours are
/// absolute time; days/weeks are calendar-based (see `SnoozeDuration`).
public struct SnoozeSheetView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    public var reminder: Reminder
    /// Injected clock for the preview; production passes the current date.
    public var now: Date

    @State private var amount: Int = 1
    @State private var unit: SnoozeUnit = .hours
    @State private var amountText: String = "1"

    public init(store: ReminderStore, reminder: Reminder, now: Date = Date()) {
        self.reminder = reminder
        self.now = now
    }

    private var duration: SnoozeDuration { SnoozeDuration(amount: amount, unit: unit) }
    private var previewDate: Date { duration.date(from: now, calendar: Calendar.current) }
    private var isValid: Bool { duration.isValid && parseDuration("\(amount) \(unit.singular)s") != nil }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ForEach(SnoozePreset.allCases, id: \.self) { preset in
                        Button {
                            store.snooze(id: reminder.id, preset: preset, now: now)
                            dismiss()
                        } label: {
                            HStack {
                                Text(preset.label)
                                Spacer()
                                Text(NudgeFormat.snoozedUntil(preset.date(from: now, calendar: Calendar.current)))
                                    .foregroundStyle(.secondary).font(.caption)
                            }
                        }
                    }
                }
                Section("Custom duration") {
                    HStack {
                        TextField("Amount", text: $amountText)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .frame(width: 90)
                            .onChange(of: amountText) { _, new in
                                amount = Int(new) ?? 0
                            }
                        Stepper("", value: $amount, in: 1...max(1, unit.maximum))
                            .labelsHidden()
                            .onChange(of: amount) { _, new in amountText = "\(new)" }
                    }
                    Picker("Unit", selection: $unit) {
                        ForEach(SnoozeUnit.allCases, id: \.self) { option in
                            Text(option.singular.capitalized + "s").tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: unit) { _, new in
                        if amount > new.maximum { amount = new.maximum; amountText = "\(new.maximum)" }
                    }
                    HStack {
                        ForEach(chipTexts, id: \.self) { chip in
                            Button(chip) {
                                if let parsed = parseDuration(chip) {
                                    unit = parsed.unit
                                    amount = parsed.amount
                                    amountText = "\(parsed.amount)"
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    if isValid {
                        Label("Snoozed until \(NudgeFormat.snoozedUntil(previewDate))", systemImage: "clock")
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Choose between 1 and about a year.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                if reminder.isSnoozed(at: now) {
                    Section {
                        Button("Unsnooze", role: .destructive) {
                            store.unsnooze(id: reminder.id, now: now)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Snooze")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Snooze") {
                        store.snooze(id: reminder.id, duration: duration, now: now)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .frame(minWidth: 360, minHeight: 420)
    }

    private var chipTexts: [String] { ["30m", "2h", "3d"] }
}
