#if !KOMET_APPSTORE
import Foundation
import UIKit
import UserNotifications

enum KometSignerNotifications {
    private static let expiryIdentifier = "komet-signer-expiry"
    private static let russian = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false

    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        ) { _, _ in }
    }

    static func scheduleExpiry(_ date: Date?) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [expiryIdentifier])
        guard let date = date, date > Date() else { return }
        let fireAt = max(Date().addingTimeInterval(60), date.addingTimeInterval(-3 * 86_400))
        let content = UNMutableNotificationContent()
        content.title = russian ? "Komet скоро истечёт" : "Komet expires soon"
        content.body = russian
            ? "Профиль подписи действует до \(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))."
            : "The signing profile is valid until \(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: fireAt
            ),
            repeats: false
        )
        center.add(UNNotificationRequest(
            identifier: expiryIdentifier,
            content: content,
            trigger: trigger
        ))
    }

    static func result(success: Bool, message: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = success
            ? (russian ? "Komet обновлён" : "Komet updated")
            : (russian ? "Не удалось обновить Komet" : "Could not update Komet")
        content.body = message
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "komet-signer-result-\(UUID().uuidString)",
            content: content,
            trigger: trigger
        ))
    }
}
#endif
