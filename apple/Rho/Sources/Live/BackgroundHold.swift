import RhoMobileCore
import SwiftUI
import UIKit

/// The app going to the background and coming back. Going, it holds an
/// iOS background task for as long as the core's `suspend` runs: the core
/// finishes the sends on their way, then closes every connection rather
/// than leave iOS to cut them. Back, it dials every machine at once
/// (`Client.resumeNow`), and each attaches its sessions again from where
/// they left off.
@MainActor
final class BackgroundHold {
    private enum State {
        /// In the foreground: the client keeps every machine connected.
        case here
        /// In the background, holding the task while the core suspends.
        case suspending(UIBackgroundTaskIdentifier)
        /// The connections are closed, and the task let go.
        case away
    }

    private let client: Client
    private var state = State.here

    init(client: Client) {
        self.client = client
    }

    func sceneMoved(to phase: ScenePhase) {
        switch (phase, state) {
        case (.background, .here):
            let task = UIApplication.shared.beginBackgroundTask(withName: "Finish sending") { [weak self] in
                MainActor.assumeIsolated { self?.outOfTime() }
            }
            state = .suspending(task)
            // Synchronous, before any later active can resume: the suspend
            // future itself may first run after that resume.
            client.beginSuspend()
            Task { [client, weak self] in
                // Active may already have run: don't end its task again or
                // move the state away after it.
                guard let self, self.isSuspending(task) else { return }
                await client.suspend()
                self.suspendEnded(task)
            }
        case let (.active, .suspending(task)):
            UIApplication.shared.endBackgroundTask(task)
            state = .here
            client.resumeNow()
        case (.active, .away):
            state = .here
            client.resumeNow()
        default:
            break
        }
    }

    private func isSuspending(_ task: UIBackgroundTaskIdentifier) -> Bool {
        guard case let .suspending(current) = state else { return false }
        return current == task
    }

    private func suspendEnded(_ task: UIBackgroundTaskIdentifier) {
        guard isSuspending(task) else { return }
        UIApplication.shared.endBackgroundTask(task)
        state = .away
    }

    /// iOS ends the background time: whatever is still on its way is cut,
    /// and goes again once the app is back.
    private func outOfTime() {
        guard case let .suspending(task) = state else { return }
        client.suspendNow()
        UIApplication.shared.endBackgroundTask(task)
        state = .away
    }
}
