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

/// A paired machine as the app lists it: what it keeps of the machine
/// (`SavedMachine`), with its connection's state. The core's `Machine`
/// holds the token and no label.
struct MachineSummary: Identifiable, Hashable {
    /// The core's `Machine.id`, which `SessionRow.machine` names.
    let id: String
    /// What the pairing string named it.
    var label: String
    /// The bridge's address.
    var address: String
    /// From `ClientEvent.connection`.
    var state: ConnectionState
    /// Whether its hello names the `push` feature, so it can notify.
    var canPush: Bool
    /// Whether this device registered for its notifications.
    var pushOn: Bool = false
}

/// What the screens show: the client's state as its events leave it, and
/// the actions they take, sent to the client. The app has one, which owns
/// the one `Client` and reads its events in one loop (`live()`); the
/// mockups fill one with fixtures, and it has no client.
@MainActor @Observable
final class Store {
    var machines: [MachineSummary]
    /// Ranked as `ClientEvent.sessionsChanged` gives them.
    var rows: [SessionRow]
    var timelines: [SessionKey: SessionTimeline]
    /// How long each turn this app watched took, by its prompt's message
    /// ID, for "Worked for": the daemon replays a session without times.
    /// M5 times them and keeps them on disk, as rho-ui's `turn_times.rs`
    /// does.
    var turnTimes: [String: Duration]
    /// Each machine's paired devices.
    var devices: [String: [PairedDevice]]
    /// The code each machine's "Pair a device" minted, while it shows.
    var pairings: [String: PairingCode]
    /// The clock "33m ago" counts from.
    var now: Date
    // B2 wires Devices to rho-ui-core's `Daemon::devices`, `pair_device`
    // and `revoke_device` through the core.
    /// Whether the machines offer their devices: the mockups' do; the live
    /// app's don't yet.
    let offersDevices: Bool
    /// The app's client; none for the mockups, whose fixtures stand still.
    @ObservationIgnored private var client: Client?

    init(
        machines: [MachineSummary] = [],
        rows: [SessionRow] = [],
        timelines: [SessionKey: SessionTimeline] = [:],
        turnTimes: [String: Duration] = [:],
        devices: [String: [PairedDevice]] = [:],
        pairings: [String: PairingCode] = [:],
        now: Date = .now,
        offersDevices: Bool
    ) {
        self.machines = machines
        self.rows = rows
        self.timelines = timelines
        self.turnTimes = turnTimes
        self.devices = devices
        self.pairings = pairings
        self.now = now
        self.offersDevices = offersDevices
    }

    /// The app's store: the machines paired before, each connecting with
    /// its token from the Keychain, and the client's events feeding it.
    static func live() -> Store {
        let store = Store(offersDevices: false)
        let client = Client()
        store.client = client
        for (saved, token) in MachineBook.load() {
            switch token {
            case let .kept(token):
                store.machines.append(MachineSummary(saved, state: .connecting))
                store.connect(Machine(id: saved.id, address: saved.address, token: token), with: client)
            case let .refused(refusal):
                store.machines.append(MachineSummary(saved, state: .failed(failure: .refused(refusal))))
            }
        }
        store.listen(to: client)
        return store
    }

    /// Applies the client's events as they come, for as long as the store
    /// lasts: the app's one loop over them.
    private func listen(to client: Client) {
        Task { [weak self] in
            while true {
                let event = await client.nextEvent()
                guard let self else { return }
                self.apply(event)
            }
        }
    }

    func apply(_ event: ClientEvent) {
        switch event {
        case let .connection(machine, state):
            set(state, of: machine)
        case let .sessionsChanged(rows):
            self.rows = rows
        case .sessionListState:
            // Whether a machine's rows are current: the list shows it in M5.
            break
        case .timelineReplaced, .timelineChanged, .turnChanged, .inputAsked, .inputResolved, .sessionDetached:
            // An attached session's: the app attaches none yet (M5).
            break
        }
    }

    private func set(_ state: ConnectionState, of machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].state = state
    }

    private func connect(_ machine: Machine, with client: Client) {
        do {
            try client.connect(machine: machine)
        } catch {
            set(.failed(failure: .failed("\(error)")), of: machine.id)
        }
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

    // The actions. Without a client, those not sent to it yet change the
    // fixtures as its events would.

    /// Turns notifications from `machine` on or off.
    func setPush(_ on: Bool, machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].pushOn = on
    }

    /// Pairs with the machine `pairing` names, as pasted or scanned, this
    /// device going by `deviceName`, keeps it, and connects to it.
    func pair(_ pairing: String, deviceName: String) async throws(PairProblem) {
        guard let client else { return }
        do {
            try MachineBook.checkReadable()
        } catch {
            throw .notKept(error.localizedDescription)
        }
        let paired: PairedMachine
        do {
            paired = try await RhoMobileCore.pair(paste: pairing, deviceName: deviceName)
        } catch let failure as PairFailure {
            throw .refused(failure)
        } catch {
            throw .refused(.Failed(message: "\(error)"))
        }
        let saved: SavedMachine
        do {
            saved = try MachineBook.keep(paired)
        } catch {
            throw .notKept(error.localizedDescription)
        }
        let summary = MachineSummary(saved, state: .connecting)
        if let index = machines.firstIndex(where: { $0.id == saved.id }) {
            machines[index] = summary
        } else {
            machines.append(summary)
        }
        connect(Machine(id: saved.id, address: saved.address, token: paired.token), with: client)
    }

    /// Forgets `machine`, its token and its sessions, and disconnects it.
    func remove(machine: String) {
        machines.removeAll { $0.id == machine }
        rows.removeAll { $0.machine == machine }
        guard let client else { return }
        client.remove(id: machine)
        MachineBook.forget(machine)
    }

    func revoke(_ device: String, on machine: String) {
        devices[machine]?.removeAll { $0.name == device }
    }

    /// Sends a prompt, or steers the running turn. M5 sends it to the
    /// Client, whose events then bring the prompt and its turn.
    func send(_ text: String, to key: SessionKey) {}

    /// Stops the running turn. M5 sends it to the Client.
    func stop(_ key: SessionKey) {}

    /// Answers a request. M5 sends it to the Client, whose events then
    /// resolve it.
    func answer(_ key: SessionKey, input: UInt64, _ reply: InputReply) {}
}

/// Why pairing kept no machine: the core paired nothing, or the app
/// couldn't keep what it paired.
enum PairProblem: Error, Hashable {
    case refused(PairFailure)
    /// The Keychain or the machines file refused, in the OS's words. The
    /// bridge spent a one-time code all the same.
    case notKept(String)
}

extension MachineSummary {
    /// A machine the app keeps, in `state`. Nothing tells the app yet
    /// whether a machine can notify (M7).
    init(_ saved: SavedMachine, state: ConnectionState) {
        self.init(id: saved.id, label: saved.label, address: saved.address, state: state, canPush: false)
    }
}
