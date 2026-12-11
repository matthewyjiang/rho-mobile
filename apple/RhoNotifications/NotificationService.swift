import UserNotifications

/// Opens rho's sealed push content and replaces the clear "Needs you"
/// alert with it. This target deliberately links none of the Rust core:
/// a notification service extension runs under a memory limit of about
/// 24 MB, and CryptoKit alone opens the small payload.
final class NotificationService: UNNotificationServiceExtension {
    private var finish: ((UNNotificationContent) -> Void)?
    private var bestAttempt: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        finish = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            bestAttempt = request.content
            finish = nil
            contentHandler(request.content)
            return
        }
        bestAttempt = content
        // Only content this extension authenticates may route a tap.
        content.userInfo.removeValue(forKey: PushUserInfo.machine)
        content.userInfo.removeValue(forKey: PushUserInfo.session)
        if case let .opened(machine, opened) = PushContentOpening.open(
            userInfo: content.userInfo,
            machineKeys: PushKeychain.allKeys()
        ) {
            content.title = opened.title
            content.body = opened.question
            content.userInfo[PushUserInfo.machine] = machine
            content.userInfo[PushUserInfo.session] = opened.session
        }
        finish = nil
        contentHandler(content)
    }

    /// A service extension gets only a moment; if opening the payload or
    /// the Keychain outlasts it, iOS still gets the clear alert rather
    /// than losing the notification.
    override func serviceExtensionTimeWillExpire() {
        guard let finish else { return }
        self.finish = nil
        if let bestAttempt {
            finish(bestAttempt)
        }
    }
}
