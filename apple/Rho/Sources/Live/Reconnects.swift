import Foundation
import RhoMobileCore

/// Each machine's connections as they come, for what the connection cut
/// off: how many times each has connected, which tells a request whether
/// another connection came since, and what waits for the next.
// core: follow-up after M6, the client attaches and resends after a cut itself.
@MainActor
final class Reconnects {
    private var counts: [String: Int] = [:]
    private var waiters: [String: [UUID: CheckedContinuation<Bool, Never>]] = [:]

    /// How many times `machine` has connected.
    func count(_ machine: String) -> Int {
        counts[machine, default: 0]
    }

    /// `machine` connected: whatever waits for it goes on.
    func connected(_ machine: String) {
        counts[machine, default: 0] += 1
        resume(machine, connected: true)
    }

    /// Nothing dials `machine` again soon: it failed, or was removed.
    func gaveUp(_ machine: String) {
        resume(machine, connected: false)
    }

    /// Waits until `machine` connects again after its connection number
    /// `after`: false once it gives up while waited for, or the task is
    /// cancelled. A machine that failed before, such as one refused at
    /// launch, never gives up here: the caller checks for it first.
    func wait(_ machine: String, after connection: Int) async -> Bool {
        if count(machine) > connection { return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                if Task.isCancelled {
                    waiter.resume(returning: false)
                } else {
                    waiters[machine, default: [:]][id] = waiter
                }
            }
        } onCancel: {
            Task { @MainActor in self.waiters[machine]?.removeValue(forKey: id)?.resume(returning: false) }
        }
    }

    private func resume(_ machine: String, connected: Bool) {
        let waiting = waiters.removeValue(forKey: machine) ?? [:]
        for waiter in waiting.values { waiter.resume(returning: connected) }
    }
}

extension ClientError {
    /// Whether the connection was cut before the daemon took the request,
    /// or there was none: the next connection may take it.
    var cutOff: Bool {
        switch self {
        case .Closed, .NotConnected: true
        default: false
        }
    }
}
