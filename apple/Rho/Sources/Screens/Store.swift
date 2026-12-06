import Foundation
import Observation
import RhoMobileCore
import UserNotifications

/// A session, by the machine it runs on and its ID there.
struct SessionKey: Hashable {
    let machine: String
    let id: String
}

extension SessionRow {
    var key: SessionKey { SessionKey(machine: machine, id: id) }
}

/// What the screens show: the client's state as its events leave it. For
/// the mockups, fixtures fill it; M4 and M5 feed it from `Client.nextEvent()`
/// and route the actions below to the `Client`.
@MainActor @Observable
final class Store {
    var machines: [MachineSummary]
    /// Ranked as `ClientEvent.sessionsChanged` gives them.
    var rows: [SessionRow]
    var transcripts: [SessionKey: Transcript]
    /// Each machine's paired devices.
    var devices: [String: [PairedDevice]]
    /// The code each machine's "Pair a device" minted, while it shows.
    var pairings: [String: PairingCode]
    /// The clock "33m ago" counts from.
    var now: Date

    init(
        machines: [MachineSummary] = [],
        rows: [SessionRow] = [],
        transcripts: [SessionKey: Transcript] = [:],
        devices: [String: [PairedDevice]] = [:],
        pairings: [String: PairingCode] = [:],
        now: Date = .now
    ) {
        self.machines = machines
        self.rows = rows
        self.transcripts = transcripts
        self.devices = devices
        self.pairings = pairings
        self.now = now
    }

    func machine(_ id: String) -> MachineSummary? {
        machines.first { $0.id == id }
    }

    func row(_ key: SessionKey) -> SessionRow? {
        rows.first { $0.key == key }
    }

    /// How many sessions need you, leaving out `except`: what the back
    /// button counts.
    func needsYou(except: SessionKey? = nil) -> Int {
        rows.count { $0.activity == .needsYou && $0.key != except }
    }

    /// The machines not connected, which the list and a session say so of.
    var troubled: [MachineSummary] {
        machines.filter { !$0.state.isConnected }
    }

    func ago(_ unixSeconds: Int64) -> String {
        shortAge(unixSeconds, now: now)
    }

    // The actions. M4 and M5 send them to the Client; here they change the
    // fixtures as the Client's events would.

    /// Turns notifications from `machine` on or off. Turning the first one
    /// on is when iOS asks for permission, and only then.
    func setPush(_ on: Bool, machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].pushOn = on
        if on {
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        }
    }

    func pair(_ pairing: String) {}

    func remove(machine: String) {
        machines.removeAll { $0.id == machine }
        rows.removeAll { $0.machine == machine }
    }

    func revoke(_ device: String, on machine: String) {
        devices[machine]?.removeAll { $0.name == device }
    }

    func send(_ text: String, to key: SessionKey) {
        guard var transcript = transcripts[key] else { return }
        transcript = Transcript(
            entries: transcript.entries + [.user(text: text)],
            inputs: transcript.inputs,
            state: .running
        )
        transcripts[key] = transcript
    }

    func stop(_ key: SessionKey) {
        guard let transcript = transcripts[key] else { return }
        transcripts[key] = Transcript(entries: transcript.entries, inputs: transcript.inputs, state: .cancelled)
    }

    func answer(_ key: SessionKey, input: UInt64, _ reply: InputReply) {
        guard let transcript = transcripts[key] else { return }
        transcripts[key] = Transcript(
            entries: transcript.entries,
            inputs: transcript.inputs.filter { $0.id != input },
            state: .running
        )
    }
}
