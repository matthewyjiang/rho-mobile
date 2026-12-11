import Observation
import UIKit
import UserNotifications

/// A place a notification tap opens.
enum PushOpenTarget: Equatable {
    /// The session whose key opened the notification.
    case session(SessionKey)
    /// No sealed content named one: the machine list.
    case machines
}

/// The app's side of remote notifications: the APNs token the app delegate
/// receives, the person's notification permission, registrations listening
/// for token changes, and the route a tap asks the navigation stack to open.
@MainActor @Observable
final class PushCenter {
    static let shared = PushCenter()

    /// APNs' device token, hex, or the UI tests' injected one.
    private(set) var deviceToken: String?
    /// Whether iOS has refused the app notification permission.
    var notificationsDenied = false
    /// What the last tapped notification opens; consumed by `AppRoot`.
    var pendingOpen: PushOpenTarget?
    /// The live store, re-registering when the token changes. The mockups
    /// have no registration to listen.
    var onTokenChange: ((String?) -> Void)?

    /// Takes the launch arguments' test token, when there is one. The
    /// Simulator can't register with APNs, so the UI tests inject one;
    /// a real build only ever uses the delegate's token.
    init() {
        #if DEBUG
        deviceToken = UserDefaults.standard.string(forKey: "push-token")
        #endif
    }

    /// The APNs device token, as hex.
    func setDeviceToken(_ token: String) {
        guard token != deviceToken else { return }
        deviceToken = token
        onTokenChange?(token)
    }

    /// Asks for notification permission, answering whether notifications
    /// may show. The UI tests can pre-grant it because the prompt belongs
    /// to Springboard rather than the app they drive; the launch argument
    /// is compiled out of Release.
    func askForNotifications() async throws -> Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "push-permission") == "granted" {
            notificationsDenied = false
            return true
        }
        #endif
        let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshPermission()
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    /// Reads whether iOS has refused permission, as the machine screen does
    /// when it appears.
    func refreshPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsDenied = settings.authorizationStatus == .denied
    }

    /// Routes a tapped notification. The extension rewrites a readable one
    /// with its machine and session; anything still clear opens the machine
    /// list, since nothing trustworthy names its machine.
    func open(machine: String?, session: String?) {
        if let machine, let session {
            pendingOpen = .session(SessionKey(machine: machine, id: session))
        } else {
            pendingOpen = .machines
        }
    }

    /// Consumes the tap's target once the stack routes it.
    func takePendingOpen() -> PushOpenTarget? {
        guard let target = pendingOpen else { return nil }
        pendingOpen = nil
        return target
    }
}
