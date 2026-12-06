import Foundation
import Observation
import RhoMobileCore

/// A session, by the machine it runs on and its ID there.
struct SessionKey: Hashable {
    let machine: String
    let id: String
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
    /// The code a "Pair a device" minted, while it shows.
    var pairing: PairingCode?
    /// The clock "33m ago" counts from.
    var now: Date

    init(
        machines: [MachineSummary] = [],
        rows: [SessionRow] = [],
        transcripts: [SessionKey: Transcript] = [:],
        devices: [String: [PairedDevice]] = [:],
        pairing: PairingCode? = nil,
        now: Date = .now
    ) {
        self.machines = machines
        self.rows = rows
        self.transcripts = transcripts
        self.devices = devices
        self.pairing = pairing
        self.now = now
    }

    func machine(_ id: String) -> MachineSummary? {
        machines.first { $0.id == id }
    }

    func row(_ key: SessionKey) -> SessionRow? {
        rows.first { $0.machine == key.machine && $0.id == key.id }
    }

    /// How many sessions need you, leaving out `except`: what the back
    /// button counts.
    func needsYou(except: SessionKey? = nil) -> Int {
        rows.count { $0.activity == .needsYou && SessionKey(machine: $0.machine, id: $0.id) != except }
    }

    /// The machines not connected, which the list and a session say so of.
    var troubled: [MachineSummary] {
        machines.filter { !$0.state.isConnected }
    }

    func ago(_ unixSeconds: Int64) -> String {
        shortAge(unixSeconds, now: now)
    }

    // The actions, which M5 sends to the Client.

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
