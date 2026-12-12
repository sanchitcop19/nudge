import Foundation
import UserNotifications
#if os(iOS)
import CoreLocation
#endif

/// Turns `NotificationPlanning` output into real UNUserNotificationRequests.
/// Re-plans the whole set on every mutation: pending `nudge-` requests are
/// cancelled first, then the current plan is scheduled — so completing,
/// snoozing, unsnoozing, or editing always leaves exactly the planned set.
/// Never requests permission itself; authorization is asked in-context from
/// Settings / first due-date creation.
@MainActor
public final class NotificationApplier {
    public static let shared = NotificationApplier()
    private init() {}

    public func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    public func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    public func sync(planned: [PlannedNotification]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ours = pending.filter { $0.identifier.hasPrefix(NotificationPlanning.identifierPrefix) }.map(\.identifier)
        if !ours.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ours) }

        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }

        for plan in planned {
            let content = UNMutableNotificationContent()
            content.title = plan.title
            content.body = plan.body
            content.sound = .default
            if let reminderId = plan.reminderId {
                content.userInfo = ["reminderId": reminderId.uuidString]
            }
            let request: UNNotificationRequest?
            if let fireDate = plan.fireDate {
                let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                request = UNNotificationRequest(identifier: plan.id, content: content, trigger: trigger)
            } else if let regionID = plan.regionIdentifier, let lat = plan.latitude, let lon = plan.longitude {
                #if os(iOS)
                let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                                              radius: plan.radiusMeters ?? 500,
                                              identifier: regionID)
                region.notifyOnEntry = plan.notifyOnEntry
                region.notifyOnExit = !plan.notifyOnEntry
                let trigger = UNLocationNotificationTrigger(region: region, repeats: true)
                request = UNNotificationRequest(identifier: plan.id, content: content, trigger: trigger)
                #else
                // macOS: place reminders are stored but do not fire (the
                // editor explains this); the plan still carries the data.
                request = nil
                #endif
            } else {
                request = nil
            }
            if let request {
                try? await center.add(request)
            }
        }
    }

    public func cancelAll() {
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            let ours = pending.filter { $0.identifier.hasPrefix(NotificationPlanning.identifierPrefix) }.map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: ours)
        }
    }
}
