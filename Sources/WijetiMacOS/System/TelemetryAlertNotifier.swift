import Foundation
import UserNotifications
import WijetiCore

/// The opt-in critical alert's only delivery path. It is never called unless the user turned the
/// alert on in the widget inspector; an isolated run or a test logs the alert but posts no system
/// notification, so verification cannot disturb the real user.
enum TelemetryAlertNotifier {
    static func requestAuthorization() {
        guard !AppDefaults.isIsolated, Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(identifier: String, title: String, body: String) {
        NSLog("telemetry alert: %@ — %@", title, body)
        guard !AppDefaults.isIsolated, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
