import EventKit
import Foundation

/// Thin EventKit read layer. Permission is requested only from Settings
/// ("Allow calendar access" next to a plain-language explanation) — never
/// on launch. Events are mapped to the pure `CalendarEventLite` snapshots
/// the derivation rules consume.
@MainActor
public final class CalendarService: ObservableObject {
    @Published public private(set) var authorizationStatus: EKAuthorizationStatus = .notDetermined

    private let eventStore = EKEventStore()

    public init() { refreshAuthorization() }

    public func refreshAuthorization() {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)
    }

    public var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .fullAccess
    }

    public func requestAccess() async -> Bool {
        let granted: Bool
        if #available(iOS 17.0, macOS 14.0, *) {
            granted = (try? await eventStore.requestFullAccessToEvents()) ?? false
        } else {
            granted = await withCheckedContinuation { continuation in
                eventStore.requestAccess(to: .event) { ok, _ in continuation.resume(returning: ok) }
            }
        }
        refreshAuthorization()
        return granted || isAuthorized
    }

    /// Upcoming events for the next 14 days (the derivation window).
    public func fetchUpcoming(now: Date = Date()) -> [CalendarEventLite] {
        guard isAuthorized else { return [] }
        let end = Calendar.current.date(byAdding: .day, value: EventKitDerivation.windowDays, to: now) ?? now
        let predicate = eventStore.predicateForEvents(withStart: now, end: end, calendars: nil)
        return eventStore.events(matching: predicate).filter { !$0.isDetached }.map { event in
            CalendarEventLite(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title ?? "(Untitled event)",
                startDate: event.startDate ?? now,
                endDate: event.endDate ?? now,
                location: event.location ?? "",
                notes: event.notes ?? "",
                isAllDay: event.isAllDay)
        }
    }

    public var statusText: String {
        switch authorizationStatus {
        case .notDetermined: return "Not asked yet"
        case .restricted: return "Restricted by this device"
        case .denied: return "Denied — enable it in system Settings if you want calendar prep reminders"
        case .authorized, .fullAccess: return "Allowed"
        @unknown default: return "Unknown"
        }
    }
}
