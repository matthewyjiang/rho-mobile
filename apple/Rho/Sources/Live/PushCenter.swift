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

/// What iOS currently lets the app's notifications do, as registration
/// reconciliation reads it. Unknown until the first refresh, so a denied
/// permission is never mistaken for a granted one.
enum PushPermission: Equatable {
    case unknown
    case notDetermined
    case granted
    case denied
}

/// The app's side of remote notifications: the APNs token or registration
/// failure the app delegate receives, the person's notification
/// permission, and the route a tap asks the navigation stack to open.
@MainActor @Observable
final class PushCenter {
    static let shared = PushCenter()

    /// APNs' device token, hex, or the UI tests' injected one.
    private(set) var deviceToken: String?
    /// Why APNs refused registration, while it stands.
    private(set) var registrationProblem: String?
    /// The notification permission, refreshed on activation and before the
    /// machine screen draws its choice.
    private(set) var permission: PushPermission = .unknown
    /// What the last tapped notification opens; consumed by `AppRoot`.
    var pendingOpen: PushOpenTarget?
    /// The live store, reconciling registrations when token or permission
    /// input changes. The mockups have no registration to listen.
    var onInputsChange: (() -> Void)?
    /// The live store's current pairing IDs, which a tap must still match.
    var currentMachines: (@MainActor () -> Set<String>)?

    /// Whether iOS has refused the app notification permission. The setter
    /// is for mockups.
    var notificationsDenied: Bool {
        get { permission == .denied }
        set { permission = newValue ? .denied : .unknown }
    }

    /// Takes the launch arguments' test token, when there is one. The
    /// Simulator can't register with APNs, so the UI tests inject one;
    /// a real build only ever uses the delegate's token.
    init() {
        #if DEBUG
        deviceToken = UserDefaults.standard.string(forKey: "push-token")
        #endif
    }

    /// The APNs device token, as hex. A fresh token answers any earlier
    /// registration failure.
    func setDeviceToken(_ token: String) {
        guard token != deviceToken || registrationProblem != nil else { return }
        deviceToken = token
        registrationProblem = nil
        onInputsChange?()
    }

    /// APNs refused registration. The error carries no device token.
    func setRegistrationFailure(_ error: any Error) {
        #if DEBUG
        // The Simulator always fails here; its UI tests inject a token.
        if UserDefaults.standard.string(forKey: "push-token") != nil { return }
        #endif
        registrationProblem = error.localizedDescription
        onInputsChange?()
    }

    /// Asks for notification permission, answering whether notifications
    /// may show. The UI tests can pre-grant or pre-deny it because the
    /// prompt belongs to Springboard rather than the app they drive; the
    /// launch argument is compiled out of Release.
    func askForNotifications() async throws -> Bool {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "push-permission") {
        case "granted":
            setPermission(.granted)
            UIApplication.shared.registerForRemoteNotifications()
            return true
        case "denied":
            setPermission(.denied)
            return false
        default:
            break
        }
        #endif
        let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshPermission()
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    /// Reads the permission again, as activation and the machine screen do:
    /// the person may have changed it in Settings while this screen stayed
    /// in the stack.
    func refreshPermission() async {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "push-permission") {
        case "granted":
            setPermission(.granted)
            return
        case "denied":
            setPermission(.denied)
            return
        default:
            break
        }
        #endif
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        setPermission(Self.permission(settings.authorizationStatus))
    }

    private func setPermission(_ permission: PushPermission) {
        guard permission != self.permission else { return }
        self.permission = permission
        onInputsChange?()
    }

    private static func permission(_ status: UNAuthorizationStatus) -> PushPermission {
        switch status {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .unknown
        }
    }

    /// Routes a tapped notification by opening its sealed payload again
    /// with the keys of machines paired now. No plaintext machine or
    /// session in `userInfo` is trusted: the service extension may have
    /// been skipped or timed out, and a notification can outlive a
    /// machine's pairing.
    func open(enc: String?, ct: String?) {
        var userInfo: [AnyHashable: Any] = [:]
        if let enc, let ct {
            userInfo["rho"] = ["enc": enc, "ct": ct]
        }
        let route = PushRouting.route(
            userInfo: userInfo,
            machineKeys: PushKeychain.allKeys(),
            currentMachines: currentMachines?() ?? []
        )
        pendingOpen = switch route {
        case let .session(machine, id): .session(SessionKey(machine: machine, id: id))
        case .machines: .machines
        }
    }

    /// Consumes the tap's target once the stack routes it.
    func takePendingOpen() -> PushOpenTarget? {
        guard let target = pendingOpen else { return nil }
        pendingOpen = nil
        return target
    }
}
