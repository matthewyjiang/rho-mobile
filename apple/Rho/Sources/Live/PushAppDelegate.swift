import OSLog
import UIKit
import UserNotifications

/// UIApplication's push callbacks, which SwiftUI's app lifecycle doesn't
/// expose: registration with APNs, the device token it answers, and taps
/// delivered to the notification center delegate.
final class PushAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private let log = Logger(subsystem: "com.matthewyjiang.rho", category: "push")

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // M7b answers nothing from the lock screen: the kinds are present so
        // a notification still carries one, but every category is actionless.
        UNUserNotificationCenter.current().setNotificationCategories(Set(
            ["rho.approval", "rho.plan", "rho.question", "rho.secret"].map {
                UNNotificationCategory(identifier: $0, actions: [], intentIdentifiers: [])
            }
        ))
        if PushCenter.shared.injectedPermission == nil { application.registerForRemoteNotifications() }
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        guard PushCenter.shared.injectedPermission == nil else { return }
        PushCenter.shared.setDeviceToken(deviceToken.map { String(format: "%02x", $0) }.joined())
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        guard PushCenter.shared.injectedPermission == nil else { return }
        log.error("registering for remote notifications failed: \(error.localizedDescription, privacy: .public)")
        PushCenter.shared.setRegistrationFailure(error)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Copy only the sealed bytes across to the main actor: the
        // notification's whole userInfo isn't Sendable, and plaintext
        // routing fields are deliberately unread.
        let userInfo = response.notification.request.content.userInfo
        let rho = userInfo["rho"] as? [String: Any]
        await PushCenter.shared.open(
            enc: rho?["enc"] as? String,
            ct: rho?["ct"] as? String
        )
    }
}
