import Foundation
import UserNotifications

/// Delivers coalesced notifications. Shows banners even while the menu is open.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()
    private var center: UNUserNotificationCenter { .current() }

    /// Demo mode: nothing reaches Notification Center, not even a permission prompt.
    var isSilent = false

    func start() {
        guard !isSilent else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func deliver(title: String, body: String) {
        guard !isSilent else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
