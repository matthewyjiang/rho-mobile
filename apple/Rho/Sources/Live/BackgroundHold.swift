import RhoMobileCore
import SwiftUI
import UIKit

/// The app going to the background and coming back (plan §1.7). Going, it
/// finishes sending what is on its way to a daemon, under a background
/// task, then closes every connection (`Client.suspend`), rather than leave
/// iOS to cut them, and lets go of the task once each machine says so.
/// Back, it dials every machine at once (`Client.resumeNow`), and each
/// attaches its sessions again from where they left off.
// core: follow-up after M6, an async `Client.suspend` finishes sends before it closes.
@MainActor
final class BackgroundHold {
    private enum State {
        /// In the foreground: the client keeps every machine connected.
        case here
        /// In the background, holding the task until nothing is on its way.
        case leaving(UIBackgroundTaskIdentifier)
        /// The connections are closing: holding the task until each machine
        /// says it is suspended.
        case closing(UIBackgroundTaskIdentifier)
        /// The connections are closed, and the task let go.
        case away
    }

    private let client: Client
    /// Whether every machine's connection is closed: suspended, or failed.
    private let allClosed: () -> Bool
    private var state = State.here
    /// How many requests are on their way to a daemon. A prompt waiting for
    /// its machine to connect again isn't on its way.
    private var inFlight = 0

    init(client: Client, allClosed: @escaping () -> Bool) {
        self.client = client
        self.allClosed = allClosed
    }

    func sceneMoved(to phase: ScenePhase) {
        switch (phase, state) {
        case (.background, .here):
            state = .leaving(UIApplication.shared.beginBackgroundTask(withName: "Finish sending") { [weak self] in
                MainActor.assumeIsolated { self?.outOfTime() }
            })
            leaveIfSent()
        case let (.active, .leaving(task)):
            UIApplication.shared.endBackgroundTask(task)
            state = .here
        case let (.active, .closing(task)):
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

    /// A machine's connection changed: closing, the task goes once every
    /// one is closed.
    func connectionsChanged() {
        guard case let .closing(task) = state, allClosed() else { return }
        UIApplication.shared.endBackgroundTask(task)
        state = .away
    }

    /// Runs `request`, a call that sends something to a daemon, counted
    /// while it is on its way, so going to the background waits for it.
    func onWire<T>(_ request: () async throws -> T) async throws -> T {
        inFlight += 1
        defer {
            inFlight -= 1
            leaveIfSent()
        }
        return try await request()
    }

    private func leaveIfSent() {
        guard case let .leaving(task) = state, inFlight == 0 else { return }
        client.suspend()
        state = .closing(task)
        connectionsChanged()
    }

    /// iOS ends the background time: whatever is still on its way is cut,
    /// and a prompt goes again, under its same key, once the app is back.
    private func outOfTime() {
        switch state {
        case let .leaving(task):
            client.suspend()
            UIApplication.shared.endBackgroundTask(task)
        case let .closing(task):
            UIApplication.shared.endBackgroundTask(task)
        case .here, .away:
            return
        }
        state = .away
    }
}
