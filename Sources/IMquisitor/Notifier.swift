import Foundation
import UserNotifications

/// Posts web notifications as native macOS notifications and reports clicks back.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Called on the main thread with (service id, web notification id).
    var onClick: ((UUID, String) -> Void)?

    /// UNUserNotificationCenter crashes when the binary is not inside an app bundle
    /// (e.g. `swift run`), so notifications are simply disabled then.
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    func setUp() {
        guard available else {
            NSLog("IMquisitor: not running from an app bundle, notifications disabled")
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, error in
            if let error { NSLog("IMquisitor: notification authorization failed: \(error)") }
        }
    }

    func post(serviceID: UUID, serviceName: String, notificationID: String,
              title: String, body: String, tag: String, silent: Bool) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        if title.isEmpty {
            content.title = serviceName
        } else {
            content.title = title
            content.subtitle = serviceName
        }
        content.body = body
        content.sound = silent ? nil : .default
        content.threadIdentifier = serviceID.uuidString
        content.userInfo = ["service": serviceID.uuidString, "nid": notificationID]
        // A web notification with a tag replaces the previous one with the same tag.
        let identifier = tag.isEmpty
            ? "\(serviceID.uuidString)/\(notificationID)"
            : "\(serviceID.uuidString)/tag/\(tag)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let service = info["service"] as? String, let id = UUID(uuidString: service) {
            let nid = info["nid"] as? String ?? ""
            DispatchQueue.main.async { self.onClick?(id, nid) }
        }
        completionHandler()
    }
}
