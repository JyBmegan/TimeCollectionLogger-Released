import Foundation
import UserNotifications

actor QuietReminderScheduler {
    static let shared = QuietReminderScheduler()
    private let identifiers = (9...23).filter { $0 % 2 == 1 }.map { "timecollection.quiet-reminder.\($0)" }

    func ensureScheduled() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert])
        }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        for hour in stride(from: 9, through: 23, by: 2) {
            var components = DateComponents()
            components.hour = hour
            components.minute = 0
            let content = UNMutableNotificationContent()
            content.title = "Time record"
            content.body = ""
            content.sound = nil
            content.interruptionLevel = .passive
            let request = UNNotificationRequest(identifier: "timecollection.quiet-reminder.\(hour)", content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true))
            try? await center.add(request)
        }
    }
}
