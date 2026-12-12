import Combine
import SwiftUI
import UserNotifications

/// Per-reminder focus timer (TickTick Pomodoro flavour): an in-app
/// countdown with a completion notification. Deliberately NOT a Live
/// Activity in v1 (see docs/COMPETITOR_FEATURES.md) — the app shows the
/// countdown while open and notifies on finish.
public struct FocusTimerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var reminder: Reminder
    @State private var minutes: Int = 25
    @State private var secondsLeft: Int = 25 * 60
    @State private var isRunning = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    public init(reminder: Reminder) { self.reminder = reminder }

    private var progress: Double {
        let total = Double(minutes * 60)
        guard total > 0 else { return 0 }
        return 1 - Double(secondsLeft) / total
    }

    public var body: some View {
        VStack(spacing: 20) {
            Text(reminder.title).font(.headline).lineLimit(2)
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: max(0, min(1, progress)))
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .spring(duration: 0.4), value: progress)
                Text(timeText).font(.system(size: 44, weight: .semibold).monospacedDigit())
            }
            .frame(width: 200, height: 200)
            .accessibilityLabel("Focus countdown \(timeText)")
            Picker("Minutes", selection: $minutes) {
                ForEach([15, 25, 50], id: \.self) { value in Text("\(value) min").tag(value) }
            }
            .pickerStyle(.segmented)
            .disabled(isRunning)
            .onChange(of: minutes) { _, new in secondsLeft = new * 60 }
            HStack(spacing: 16) {
                Button(isRunning ? "Pause" : (secondsLeft < minutes * 60 ? "Resume" : "Start focus")) {
                    isRunning.toggle()
                }
                .buttonStyle(.borderedProminent)
                Button("Reset") {
                    isRunning = false
                    secondsLeft = minutes * 60
                }
                .buttonStyle(.bordered)
            }
            Text("You'll get a notification when the focus session ends.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(minWidth: 340)
        .onReceive(timer) { _ in
            guard isRunning else { return }
            if secondsLeft > 0 {
                secondsLeft -= 1
            }
            if secondsLeft == 0 {
                isRunning = false
                scheduleFinishNotification()
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    private var timeText: String {
        let m = secondsLeft / 60
        let s = secondsLeft % 60
        return String(format: "%d:%02d", m, s)
    }

    private func scheduleFinishNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Focus complete"
        content.body = "Your focus time on \u{201C}\(reminder.title)\u{201D} is done."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "nudge-focus-\(reminder.id.uuidString)-\(Int(Date().timeIntervalSince1970))",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
