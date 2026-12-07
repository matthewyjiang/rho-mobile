import Foundation
import Observation
import RhoMobileCore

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
    var timelines: [SessionKey: SessionTimeline]
    /// How long each turn this app watched took, by its prompt's message
    /// ID, for "Worked for": the daemon replays a session without times.
    /// M5 keeps them on disk, as rho-ui's `turn_times.rs` does.
    var turnTimes: [String: Duration]
    /// Each machine's paired devices.
    var devices: [String: [PairedDevice]]
    /// The code each machine's "Pair a device" minted, while it shows.
    var pairings: [String: PairingCode]
    /// The clock "33m ago" counts from.
    var now: Date

    init(
        machines: [MachineSummary] = [],
        rows: [SessionRow] = [],
        timelines: [SessionKey: SessionTimeline] = [:],
        turnTimes: [String: Duration] = [:],
        devices: [String: [PairedDevice]] = [:],
        pairings: [String: PairingCode] = [:],
        now: Date = .now
    ) {
        self.machines = machines
        self.rows = rows
        self.timelines = timelines
        self.turnTimes = turnTimes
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

    /// Turns notifications from `machine` on or off.
    func setPush(_ on: Bool, machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].pushOn = on
    }

    /// Redeems a pairing string. M4 sends it to the machine's bridge; the
    /// sheet then closes, or shows the refusal.
    func pair(_ pairing: String) {}

    func remove(machine: String) {
        machines.removeAll { $0.id == machine }
        rows.removeAll { $0.machine == machine }
    }

    func revoke(_ device: String, on machine: String) {
        devices[machine]?.removeAll { $0.name == device }
    }

    /// Sends a prompt, or steers the running turn: either opens a turn,
    /// and a steer finishes the one it joins, as the daemon replays it.
    func send(_ text: String, to key: SessionKey) {
        guard var timeline = timelines[key] else { return }
        endTurn(of: &timeline)
        let prompt = UInt32(timeline.rows.count)
        timeline.rows.append(.user(id: UUID().uuidString, text: text))
        timeline.turns.append(Turn(rows: RowSpan(start: prompt, end: prompt + 1), working: nil))
        timeline.state = .running
        timeline.running = RunningTurn(turn: UInt32(timeline.turns.count - 1), since: Int64(now.timeIntervalSince1970))
        timelines[key] = timeline
    }

    func stop(_ key: SessionKey) {
        guard var timeline = timelines[key] else { return }
        endTurn(of: &timeline)
        timeline.state = .cancelled
        timelines[key] = timeline
    }

    /// Times the running turn, which ended now, under its prompt.
    private func endTurn(of timeline: inout SessionTimeline) {
        guard let running = timeline.running else { return }
        timeline.running = nil
        let prompt = timeline.turns[Int(running.turn)].rows.start
        if case let .user(id, _) = timeline.rows[Int(prompt)] {
            turnTimes[id] = .seconds(Int64(now.timeIntervalSince1970) - running.since)
        }
    }

    func answer(_ key: SessionKey, input: UInt64, _ reply: InputReply) {
        timelines[key]?.inputs.removeAll { $0.id == input }
        timelines[key]?.state = .running
    }
}
