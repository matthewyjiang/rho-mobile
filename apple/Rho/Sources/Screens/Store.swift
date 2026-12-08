import Foundation
import Observation
import RhoMobileCore
import SwiftUI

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
    /// Why each machine's rows may be out of date, in rho's words, while
    /// reading its list fails: its rows stand as last read
    /// (`ClientEvent.sessionListState`).
    var staleLists: [String: String]
    /// The timeline of each session a screen shows, once the client
    /// attached it.
    var timelines: [SessionKey: SessionTimeline]
    /// Why a session a screen shows stopped being followed, until it is
    /// again.
    var detached: [SessionKey: DetachReason]
    /// Each machine's paired devices, once a screen read them.
    var devices: [String: DeviceList]
    /// The time the mockups' clock stands at, so every shot says the same;
    /// nil for the app, whose screens follow the real one.
    let clock: Date?
    /// The app's client; none for the mockups, whose fixtures stand still
    /// but for the answers to their requests (`answer`).
    @ObservationIgnored private var client: Client?
    /// The sessions the screens show, each followed while its machine is
    /// connected.
    @ObservationIgnored private var watched: Set<SessionKey> = []
    /// The sessions the client follows, or is attaching.
    @ObservationIgnored private var following: Set<SessionKey> = []
    @ObservationIgnored private let reconnects = Reconnects()
    /// Going to the background and back; none for the mockups.
    @ObservationIgnored private var hold: BackgroundHold?

    init(
        machines: [MachineSummary] = [],
        rows: [SessionRow] = [],
        staleLists: [String: String] = [:],
        timelines: [SessionKey: SessionTimeline] = [:],
        detached: [SessionKey: DetachReason] = [:],
        devices: [String: DeviceList] = [:],
        clock: Date? = nil
    ) {
        self.machines = machines
        self.rows = rows
        self.staleLists = staleLists
        self.timelines = timelines
        self.detached = detached
        self.devices = devices
        self.clock = clock
    }

    /// The app's store: the machines paired before, each connecting with
    /// its token from the Keychain, and the client's events feeding it. The
    /// client keeps the times of the turns it watches in Application
    /// Support, for "Worked for".
    static func live() -> Store {
        let store = Store()
        let times = URL.applicationSupportDirectory.appending(path: "turn-times.txt")
        let client = Client.withTurnTimes(path: times.path(percentEncoded: false))
        store.client = client
        store.hold = BackgroundHold(client: client) { [weak store] in
            store?.machines.allSatisfy { $0.state.isSuspended || $0.state.isFailed } ?? true
        }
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
        case let .sessionListState(machine, .stale(message)):
            staleLists[machine] = message
        case let .sessionListState(machine, .current):
            staleLists[machine] = nil
        case let .timelineReplaced(machine, session, _, timeline):
            // A `.tail` or a `.reset`, the whole timeline comes again.
            let key = SessionKey(machine: machine, id: session)
            guard watched.contains(key) else { return }
            timelines[key] = timeline
            detached[key] = nil
        case let .timelineChanged(machine, session, change):
            let key = SessionKey(machine: machine, id: session)
            if timelines[key]?.apply(change) == false {
                // A change was missed: take the client's timeline whole.
                if let whole = try? client?.timeline(machine: machine, session: session) { timelines[key] = whole }
            }
        case let .turnChanged(machine, session, state):
            timelines[SessionKey(machine: machine, id: session)]?.state = state
        case let .inputAsked(machine, session, input):
            timelines[SessionKey(machine: machine, id: session)]?.inputs.append(input)
        case let .inputResolved(machine, session, input):
            timelines[SessionKey(machine: machine, id: session)]?.inputs.removeAll { $0.id == input }
        case let .sessionDetached(machine, session, reason):
            let key = SessionKey(machine: machine, id: session)
            following.remove(key)
            guard watched.contains(key) else { return }
            detached[key] = reason
            // A reattach that failed may go once more (`Client.attach`).
            if case .failed = reason { attach(key) }
        }
    }

    private func set(_ state: ConnectionState, of machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].state = state
        if state.isConnected {
            reconnects.connected(machine)
            // The client follows its sessions again itself; these it
            // couldn't attach before.
            for key in watched where key.machine == machine { attach(key) }
        } else if state.isFailed {
            // Nothing dials it again until the app comes back.
            reconnects.gaveUp(machine)
        }
        hold?.connectionsChanged()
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

    // MARK: Following sessions

    /// Follows session `key` while a screen shows it: attached whenever its
    /// machine is connected, and again after each reconnect, from where it
    /// left off.
    func watch(_ key: SessionKey) {
        guard client != nil else { return }
        watched.insert(key)
        attach(key)
    }

    /// Stops following session `key`, which no screen shows any more.
    func unwatch(_ key: SessionKey) {
        guard client != nil else { return }
        watched.remove(key)
        timelines[key] = nil
        detached[key] = nil
        if following.remove(key) != nil { detach(key) }
    }

    /// Attaches `key` if a screen shows it and its machine is connected,
    /// unless the client follows it already or it was deleted.
    // core: follow-up after M6, `Client.attach` remembers a session while its machine is offline.
    private func attach(_ key: SessionKey) {
        guard let client, watched.contains(key), !following.contains(key), detached[key] != .deleted,
              machine(key.machine)?.state.isConnected == true
        else { return }
        following.insert(key)
        let connection = reconnects.count(key.machine)
        Task {
            do {
                try await client.attach(machine: key.machine, session: key.id)
            } catch {
                following.remove(key)
                if (error as? ClientError)?.cutOff == true {
                    // The next connection attaches it, unless it came already.
                    if reconnects.count(key.machine) > connection { attach(key) }
                } else if watched.contains(key) {
                    detached[key] = .failed(message: words(of: error))
                }
                return
            }
            // The screen went while it attached.
            if !watched.contains(key) { detach(key) }
        }
    }

    private func detach(_ key: SessionKey) {
        guard let client else { return }
        Task { try? await client.detach(machine: key.machine, session: key.id) }
    }

    // MARK: Background and foreground

    /// Follows the scene, going to the background and coming back
    /// (`BackgroundHold`).
    func sceneMoved(to phase: ScenePhase) {
        hold?.sceneMoved(to: phase)
    }

    // MARK: Actions

    // Without a client, those not sent to it yet change the fixtures as its
    // events would.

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
        // Its devices are read afresh: this device may be another now.
        devices[saved.id] = nil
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
        staleLists[machine] = nil
        devices[machine] = nil
        timelines = timelines.filter { $0.key.machine != machine }
        detached = detached.filter { $0.key.machine != machine }
        following = following.filter { $0.machine != machine }
        reconnects.gaveUp(machine)
        guard let client else { return }
        client.remove(id: machine)
        MachineBook.forget(machine)
    }

    // MARK: Devices

    /// Reads `machine`'s paired devices afresh. A read that fails keeps the
    /// devices last read, and says why.
    func loadDevices(of machine: String) async {
        guard let client else { return }
        do {
            let read = try await client.devices(machine: machine)
            updateDevices(of: machine) { $0 = DeviceList(read) }
        } catch {
            updateDevices(of: machine) { $0.problem = words(of: error) }
        }
    }

    /// Mints a one-time pairing for a new device on `machine`, which names
    /// itself when it redeems the code.
    func pairDevice(on machine: String) async throws -> PairingCode {
        guard let client else { throw ClientError.NotConnected(machine: machine) }
        return try await client.pairDevice(machine: machine)
    }

    /// Revokes `device` of `machine`, then reads the devices afresh: one
    /// revoked elsewhere meanwhile counts as revoked. Revoking this device
    /// removes the machine here too, as its token no longer gets in. Why it
    /// failed goes with the devices.
    // Re-pairing a machine by code leaves its old device paired: the app
    // can't name it (it learns its own name only over a connection on
    // that token), so the user revokes it here.
    func revoke(_ device: PairedDevice, on machine: String) async {
        updateDevices(of: machine) { $0.problem = nil }
        if let client, let hold {
            do {
                try await hold.onWire { try await client.revokeDevice(machine: machine, name: device.name) }
            } catch {
                updateDevices(of: machine) { $0.problem = words(of: error) }
                return
            }
        } else {
            updateDevices(of: machine) { list in list.devices.removeAll { $0.name == device.name } }
        }
        // On a rho before 3.14 the bridge may still take this device's token,
        // as the screen says before the revoke; the token is forgotten here.
        if device.thisDevice { return remove(machine: machine) }
        await loadDevices(of: machine)
    }

    /// Changes `machine`'s devices as `change` does: nothing for a machine
    /// no longer listed, as one removed while a call to it was on its way.
    private func updateDevices(of machine: String, _ change: (inout DeviceList) -> Void) {
        guard self.machine(machine) != nil else { return }
        change(&devices[machine, default: DeviceList()])
    }

    // MARK: Sessions

    /// Sends `text` to session `key`: a steer while its turn runs, else a
    /// prompt, which returns once its turn began. A prompt the connection
    /// cut off goes again under the same `PromptKey` once the machine is
    /// back, so it starts one turn at most, unless the machine fails
    /// meanwhile or the caller's task is cancelled; a steer has no key, so
    /// it isn't sent again.
    func send(_ text: String, to key: SessionKey) async throws {
        guard let client, let hold else { return }
        if timelines[key]?.state.runningTurn != nil {
            try await hold.onWire { try await client.steer(machine: key.machine, session: key.id, text: text) }
            return
        }
        let prompt = PromptKey()
        // core: follow-up after M6, `Client.prompt` resends after a cut itself.
        while true {
            let connection = reconnects.count(key.machine)
            do {
                return try await hold.onWire {
                    try await client.prompt(machine: key.machine, session: key.id, text: text, key: prompt)
                }
            } catch let error as ClientError where error.cutOff {
                guard machine(key.machine)?.state.isFailed == false,
                      await reconnects.wait(key.machine, after: connection)
                else { throw error }
            }
        }
    }

    /// Stops session `key`'s running turn.
    func stop(_ key: SessionKey) async throws {
        guard let client, let hold else { return }
        try await hold.onWire { try await client.stop(machine: key.machine, session: key.id) }
    }

    /// Answers request `input` of session `key` with `reply`, returning
    /// once the daemon took it, or found it closed already; the request
    /// then closes, as the client's `inputResolved` says. Going to the
    /// background waits for it. An answer the connection cut off isn't
    /// sent again: the request may have closed meanwhile, and its card
    /// says why it stayed. The mockups' request closes at once, as if the
    /// daemon took it.
    func answer(_ key: SessionKey, input: UInt64, _ reply: InputReply) async throws {
        guard let client, let hold else {
            timelines[key]?.inputs.removeAll { $0.id == input }
            return
        }
        try await hold.onWire {
            try await client.answer(machine: key.machine, session: key.id, input: input, reply: reply)
        }
    }

    /// What went wrong with a call to the client, in rho's words (the
    /// core's `Display` of a `ClientError`), naming a machine by its label.
    func words(of error: any Error) -> String {
        switch error as? ClientError {
        case let .NotConnected(machine)?: "\(self.machine(machine)?.label ?? machine) isn't connected"
        // One kept without a token the client could connect with.
        case let .UnknownMachine(machine)?: self.machine(machine).map { "\($0.label) isn't connected" } ?? "The machine was removed"
        case let error?: error.description
        case nil: error.localizedDescription
        }
    }
}

/// A machine's paired devices as last read, and why the last read or
/// revoke failed, until the next.
struct DeviceList {
    var devices: [PairedDevice] = []
    /// Whether revoking one there shuts it out: not on a rho before 3.14
    /// (`PairedDevices.revokesOnTheBridge`).
    var revokesOnTheBridge = true
    var problem: String?
}

extension DeviceList {
    /// The devices a read gave.
    init(_ read: PairedDevices) {
        self.init(devices: read.devices, revokesOnTheBridge: read.revokesOnTheBridge)
    }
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
