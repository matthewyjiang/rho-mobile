import Foundation
import Observation
import RhoMobileCore
import SwiftUI

/// A session, by the machine it runs on and its ID there.
struct SessionKey: Hashable {
    let machine: String
    let id: String
}

/// A paired machine as the app lists it: what it keeps of the machine
/// (`SavedMachine`), with its connection's state. The core's `Machine`
/// holds the token and no label.
struct MachineSummary: Identifiable, Hashable {
    /// The core's `Machine.id`, which `ListRow.machine` names.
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
    /// Whether its daemon takes attachments in a steer.
    var steersWithAttachments = false
}

/// What the screens show: the client's state as its events leave it, and
/// the actions they take, sent to the client. The app has one, which owns
/// the one `Client` and reads its events in one loop (`live()`); the
/// mockups fill one with fixtures, and it has no client.
@MainActor @Observable
final class Store {
    var machines: [MachineSummary]
    /// The session list, as `ClientEvent.sessionsChanged` gives it.
    var list: SessionListing
    /// Why the last move of a session failed, in rho's words, while the
    /// app says so: the row that moved may be gone by then.
    var moveProblem: String?
    /// Why each machine's push registration or unregistration last failed,
    /// in rho's or the Keychain's words.
    var pushProblems: [String: String] = [:]
    /// The push token, permission and tap routing the app delegate feeds.
    let pushCenter: PushCenter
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
    /// The agents of each session followed that has any, as rho-ui's
    /// desktop lists them in its Agents tab (`Client.agents`), again with
    /// each list the client sends.
    var agents: [SessionKey: AgentsListing]
    /// What each machine offers a new session, and its folders by
    /// machine and path ("" for its home), for the mockups; the app asks
    /// its client.
    @ObservationIgnored private let startFixtures: [String: StartChoices]
    @ObservationIgnored private let folderFixtures: [String: [String: Folders]]
    /// The time the mockups' clock stands at, so every shot says the same;
    /// nil for the app, whose screens follow the real one.
    let clock: Date?
    /// The images the sessions' transcripts show.
    let pictures: Pictures
    /// The app's client; none for the mockups, whose fixtures stand still
    /// but for the answers to their requests (`answer`).
    @ObservationIgnored private var client: Client?
    /// The sessions the screens show, which the client follows.
    @ObservationIgnored private var watched: Set<SessionKey> = []
    /// The sessions `start` follows on their way to the screen that will
    /// show them, which no screen of the stack names yet.
    @ObservationIgnored private var starting: Set<SessionKey> = []
    /// Going to the background and back; none for the mockups.
    @ObservationIgnored private var hold: BackgroundHold?

    init(
        machines: [MachineSummary] = [],
        list: SessionListing = .empty,
        staleLists: [String: String] = [:],
        timelines: [SessionKey: SessionTimeline] = [:],
        detached: [SessionKey: DetachReason] = [:],
        devices: [String: DeviceList] = [:],
        agents: [SessionKey: AgentsListing] = [:],
        pushCenter: PushCenter = .shared,
        startChoices: [String: StartChoices] = [:],
        folders: [String: [String: Folders]] = [:],
        clock: Date? = nil,
        pictures: Pictures = Pictures { _ in throw CancellationError() }
    ) {
        self.machines = machines
        self.list = list
        self.staleLists = staleLists
        self.timelines = timelines
        self.detached = detached
        self.devices = devices
        self.agents = agents
        self.pushCenter = pushCenter
        startFixtures = startChoices
        folderFixtures = folders
        self.clock = clock
        self.pictures = pictures
    }

    /// The app's store: the machines paired before, each connecting with
    /// its token from the Keychain, and the client's events feeding it.
    static func live() -> Store {
        let client = Client()
        let pictures = Pictures { key in
            try await client.image(machine: key.session.machine, session: key.session.id, image: key.image)
        }
        let store = Store(pictures: pictures)
        store.client = client
        store.hold = BackgroundHold(client: client)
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
        store.pushCenter.onTokenChange = { [weak store] _ in
            store?.registerPushWhereNeeded()
        }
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
        case let .sessionsChanged(list):
            // It comes again unchanged when only a followed session's
            // agents did.
            if self.list != list { self.list = list }
            for key in watched { readAgents(key) }
        case let .sessionListState(machine, .stale(message)):
            staleLists[machine] = message
        case let .sessionListState(machine, .current):
            staleLists[machine] = nil
        case let .timelineReplaced(machine, session, resume, timeline):
            // A `.tail` or a `.reset`, the whole timeline comes again.
            let key = SessionKey(machine: machine, id: session)
            guard watched.contains(key) else { return }
            if resume == .reset {
                // Entries may have gone or moved while the app was away.
                pictures.forgetEntries(in: key, from: 0)
            }
            timelines[key] = timeline
            detached[key] = nil
            // A reconnect attaches the session again; what a cut-off read
            // couldn't fetch may be read now.
            pictures.retryUnread(in: key)
        case let .timelineChanged(machine, session, change):
            let key = SessionKey(machine: machine, id: session)
            if let entry = change.truncatedEntry {
                pictures.forgetEntries(in: key, from: entry)
            }
            if timelines[key]?.apply(change) == false {
                // A change was missed: take the client's timeline whole.
                if let whole = try? client?.timeline(machine: machine, session: session) { timelines[key] = whole }
            }
        case let .turnChanged(machine, session, state):
            let key = SessionKey(machine: machine, id: session)
            timelines[key]?.state = state
            // A turn that ended may have written the files its pictures
            // name.
            if state.runningTurn == nil { pictures.retryUnread(in: key) }
        case let .composingChanged(machine, session, composing):
            timelines[SessionKey(machine: machine, id: session)]?.composing = composing
        case let .inputAsked(machine, session, input):
            timelines[SessionKey(machine: machine, id: session)]?.inputs.append(input)
        case let .inputResolved(machine, session, input):
            timelines[SessionKey(machine: machine, id: session)]?.inputs.removeAll { $0.id == input }
        case let .sessionDetached(machine, session, reason):
            let key = SessionKey(machine: machine, id: session)
            guard watched.contains(key) else { return }
            detached[key] = reason
        }
    }

    private func set(_ state: ConnectionState, of machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].state = state
        if state.isConnected {
            // Capabilities, not connection states: a cut keeps the last
            // hello's answers until the next one.
            machines[index].steersWithAttachments = client?.steersWithAttachments(machine: machine) == true
            machines[index].canPush = client?.sendsPush(machine: machine) == true
            if machines[index].pushOn {
                Task { await registerPush(machine: machine) }
            } else if machines[index].canPush {
                // Unregistering is idempotent, so a connect settles one a
                // tap off couldn't reach while the machine was cut.
                unregisterPush(machine: machine)
            }
        }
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

    func row(_ key: SessionKey) -> ListRow? {
        list.rows.first { $0.key == key }
    }

    /// Why the session's runtime takes no attachments, once its engine has
    /// said; nil when it takes them.
    func attachmentsRefused(for key: SessionKey) -> String? {
        client?.attachmentsRefused(machine: key.machine, session: key.id)
    }

    /// How many sessions need you, leaving out `except`: what the back
    /// button counts.
    func needsYou(except: SessionKey? = nil) -> Int {
        list.rows.count { $0.status?.kind == .needsYou && $0.key != except }
    }

    /// The time now, as the screens show it.
    var now: Date { clock ?? .now }

    func ago(_ unixSeconds: Int64) -> String {
        shortAge(unixSeconds, now: now)
    }

    // MARK: Following sessions

    /// Follows the sessions `keys` names, the screens of the navigation
    /// stack, and no others: a session stays followed while a screen it
    /// opened, such as its agents, shows over it. `top`, the session the
    /// top screen shows, is on screen: the person sees it, so its Done
    /// clears, and while the app is in front a turn that ends there
    /// leaves none.
    func follow(_ keys: Set<SessionKey>, onScreen top: SessionKey?) {
        let keys = keys.union(starting)
        for key in watched.subtracting(keys) { unwatch(key) }
        for key in keys.subtracting(watched) { watch(key) }
        show(top)
    }

    /// Puts session `key` on screen, or none, in place of the one there.
    private func show(_ key: SessionKey?) {
        guard let client else { return }
        if let key {
            client.onScreen(machine: key.machine, session: key.id)
        } else {
            client.offScreen()
        }
    }

    /// Follows session `key`: attached whenever its machine is connected,
    /// and again after each reconnect, from where it left off.
    private func watch(_ key: SessionKey) {
        guard client != nil else { return }
        watched.insert(key)
        readAgents(key)
        attach(key)
    }

    /// Reads session `key`'s agents, which change only as a list comes.
    private func readAgents(_ key: SessionKey) {
        guard let client else { return }
        let read = client.agents(machine: key.machine, session: key.id)
        if agents[key] != read { agents[key] = read }
    }

    /// Stops following session `key`, which no screen shows any more.
    private func unwatch(_ key: SessionKey) {
        guard client != nil else { return }
        watched.remove(key)
        timelines[key] = nil
        agents[key] = nil
        detached[key] = nil
        pictures.forget(key)
        detach(key)
    }

    /// Asks the client to follow `key` while a screen shows it. The client
    /// keeps it wanted while its machine is offline and attaches it when it
    /// connects.
    private func attach(_ key: SessionKey) {
        guard let client, watched.contains(key), detached[key] != .deleted else { return }
        Task {
            do {
                try await client.attach(machine: key.machine, session: key.id)
            } catch {
                if watched.contains(key) {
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

    /// Reads the app's notification permission for the machine screen. The
    /// mockups set the state they draw instead.
    func refreshNotificationPermission() async {
        guard client != nil else { return }
        await pushCenter.refreshPermission()
    }

    /// Follows the scene: whether the person sees the app, for what is on
    /// screen, and going to the background and coming back
    /// (`BackgroundHold`).
    func sceneMoved(to phase: ScenePhase) {
        client?.setFocus(focus: phase == .active ? .focused : .unfocused)
        hold?.sceneMoved(to: phase)
    }

    // MARK: Actions

    // Without a client, those not sent to it yet change the fixtures as its
    // events would.

    /// Turns notifications from `machine` on or off. The first turn-on asks
    /// iOS for notification permission; granted, it registers the machine on
    /// every later connect, and off unregisters. The mockups, which have no
    /// client, take the state their fixtures ask for directly.
    func setPush(_ on: Bool, machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        guard client != nil else {
            machines[index].pushOn = on
            return
        }
        if !on {
            machines[index].pushOn = false
            persistPush(false, machine: machine)
            unregisterPush(machine: machine)
            return
        }
        Task {
            let granted: Bool
            do {
                granted = try await pushCenter.askForNotifications()
            } catch {
                if self.machine(machine) != nil { pushProblems[machine] = words(of: error) }
                return
            }
            guard granted,
                  let index = machines.firstIndex(where: { $0.id == machine })
            else { return }
            do {
                // The machine's key is made on this first turn-on, whether
                // APNs or the daemon can register it just yet.
                _ = try PushKeychain.publicKey(for: machine)
            } catch {
                pushProblems[machine] = words(of: error)
                return
            }
            machines[index].pushOn = true
            persistPush(true, machine: machine)
            await registerPush(machine: machine)
        }
    }

    /// Keeps the choice with the machine; the choice still applies to this
    /// launch when the file refuses, which the machine screen says.
    private func persistPush(_ on: Bool, machine: String) {
        do {
            try MachineBook.setPush(on, machine: machine)
        } catch {
            pushProblems[machine] = words(of: error)
        }
    }

    /// Registers every machine whose choice is on and whose connection is
    /// up, as when APNs replaces this device's token.
    private func registerPushWhereNeeded() {
        for machine in machines where machine.pushOn && machine.state.isConnected {
            Task { await registerPush(machine: machine.id) }
        }
    }

    /// Registers this device with `machine`, making its key the first time.
    /// Nothing is an error while APNs has yet to answer: a token update
    /// calls again. Registering on every connect lets the daemon replace a
    /// token it dropped as dead.
    private func registerPush(machine: String) async {
        guard let client,
              let summary = self.machine(machine),
              summary.pushOn, summary.canPush, summary.state.isConnected,
              let token = pushCenter.deviceToken
        else { return }
        do {
            let key = try PushKeychain.publicKey(for: machine)
            _ = try await client.registerPush(machine: machine, token: token, environment: Self.pushEnvironment, key: key)
            if self.machine(machine)?.pushOn != true {
                // The registration may have started before the choice
                // changed; reconcile what the daemon ends with below.
                unregisterPush(machine: machine)
            } else {
                pushProblems[machine] = nil
            }
        } catch {
            if self.machine(machine) != nil { pushProblems[machine] = words(of: error) }
        }
    }

    /// Unregisters this device from `machine`'s push. A disconnected daemon
    /// can't take it; the next connect or removal is another best effort.
    private func unregisterPush(machine: String) {
        guard let client else { return }
        Task {
            do {
                _ = try await client.unregisterPush(machine: machine)
                if self.machine(machine)?.pushOn == true {
                    // A connect may have started this unregister before the
                    // choice changed; reconcile what the daemon ends with.
                    Task { await registerPush(machine: machine) }
                } else {
                    pushProblems[machine] = nil
                }
            } catch {
                if self.machine(machine) != nil { pushProblems[machine] = words(of: error) }
            }
        }
    }

    /// Debug builds use APNs' sandbox, TestFlight's Release builds
    /// production. `PUSH_ENVIRONMENT_SANDBOX` is a build setting compiled
    /// in for Debug, never a runtime guess at the signature.
    private static var pushEnvironment: PushEnvironment {
        #if PUSH_ENVIRONMENT_SANDBOX
        .sandbox
        #else
        .production
        #endif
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

    /// Forgets `machine`, its token, push key and sessions, and disconnects
    /// it. Its screens go at once; unregistering first is best-effort, so a
    /// daemon that can't answer still loses the machine here.
    func remove(machine: String) async {
        machines.removeAll { $0.id == machine }
        staleLists[machine] = nil
        devices[machine] = nil
        pushProblems[machine] = nil
        timelines = timelines.filter { $0.key.machine != machine }
        detached = detached.filter { $0.key.machine != machine }
        agents = agents.filter { $0.key.machine != machine }
        guard let client else {
            MachineBook.forget(machine)
            return
        }
        _ = try? await client.unregisterPush(machine: machine)
        client.remove(id: machine)
        MachineBook.forget(machine)
    }

    // MARK: The session list

    /// Opens, folds or pages what `toggle` names; the list comes again.
    func toggle(_ toggle: ListToggle) {
        client?.toggle(toggle: toggle)
    }

    /// Keeps the list to the sessions `query` matches.
    func search(_ query: String) {
        client?.search(query: query)
    }

    /// Keeps the list to `machine`'s sessions, or every machine's.
    func filter(machine: String?) {
        client?.filter(machine: machine)
    }

    /// Moves session `key` as `step` says: the list shows it at once, and
    /// its daemon keeps it, or says why not in `moveProblem`.
    func move(_ key: SessionKey, to step: SessionMove) {
        guard let client else { return }
        Task {
            do {
                try await client.moveSession(machine: key.machine, session: key.id, to: step)
            } catch {
                moveProblem = words(of: error)
            }
        }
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
        if let client {
            do {
                try await client.revokeDevice(machine: machine, name: device.name)
            } catch {
                updateDevices(of: machine) { $0.problem = words(of: error) }
                return
            }
        } else {
            updateDevices(of: machine) { list in list.devices.removeAll { $0.name == device.name } }
        }
        // On a rho before 3.14 the bridge may still take this device's token,
        // as the screen says before the revoke; the token is forgotten here.
        if device.thisDevice {
            await remove(machine: machine)
            return
        }
        await loadDevices(of: machine)
    }

    /// Changes `machine`'s devices as `change` does: nothing for a machine
    /// no longer listed, as one removed while a call to it was on its way.
    private func updateDevices(of machine: String, _ change: (inout DeviceList) -> Void) {
        guard self.machine(machine) != nil else { return }
        change(&devices[machine, default: DeviceList()])
    }

    // MARK: Sessions

    /// Sends `text` and its attachments to session `key`: a steer while
    /// its turn runs, else a prompt, which returns once its turn began. The
    /// client sends one again after a cut, until the daemon acks it, the
    /// machine fails, or the session leaves the stack.
    func send(_ text: String, attachments: [OutgoingAttachment] = [], to key: SessionKey) async throws {
        guard let client else { return }
        if timelines[key]?.state.runningTurn != nil {
            try await client.steer(machine: key.machine, session: key.id, text: text, attachments: attachments)
        } else {
            try await client.prompt(machine: key.machine, session: key.id, text: text, attachments: attachments, key: PromptKey())
        }
    }

    /// Stops session `key`'s running turn.
    func stop(_ key: SessionKey) async throws {
        guard let client else { return }
        try await client.stop(machine: key.machine, session: key.id)
    }

    /// Answers request `input` of session `key` with `reply`, returning
    /// once the daemon took it, or found it closed already; the request
    /// then closes, as the client's `inputResolved` says. Going to the
    /// background waits for it; one a connection cuts off goes again, as
    /// the daemon treats answering one already closed as done. The
    /// mockups' request closes at once, as if the daemon took it.
    func answer(_ key: SessionKey, input: UInt64, _ reply: InputReply) async throws {
        guard let client else {
            timelines[key]?.inputs.removeAll { $0.id == input }
            return
        }
        try await client.answer(machine: key.machine, session: key.id, input: input, reply: reply)
    }

    // MARK: Starting a session

    /// What `machine` offers a new session or lead: its projects, the most
    /// recently used first, and what may run it.
    func startChoices(on machine: String) async throws -> StartChoices {
        guard let client else {
            guard let choices = startFixtures[machine] else { throw ClientError.NotConnected(machine: machine) }
            return choices
        }
        return try await client.startChoices(machine: machine)
    }

    /// `folder` of `machine` and its subfolders, or its home's with nil.
    func folders(on machine: String, at folder: String?) async throws -> Folders {
        guard let client else {
            guard let folders = folderFixtures[machine]?[folder ?? ""] else { throw ClientError.NotConnected(machine: machine) }
            return folders
        }
        return try await client.folders(machine: machine, folder: folder)
    }

    /// Starts `opening` on `machine` with `prompt` as its first, as rho-ui's
    /// desktop starts a draft: opens the session, follows it, and sends the
    /// prompt, returning once its turn began. Going to the background waits
    /// for the daemon writes under way. The client sends a cut prompt again
    /// under the same key while the session still is; a start cancelled
    /// meanwhile lets it go. One whose prompt never went, or that its daemon
    /// refused, is let go (`Client.letGo`), with the folder made for it; one
    /// whose prompt was cut may have started, so it only stops being followed.
    func start(
        _ opening: Opening,
        on machine: String,
        prompt: String,
        attachments: [OutgoingAttachment] = []
    ) async throws -> SessionKey {
        guard let client else { return SessionKey(machine: machine, id: "new") }
        // One logical write across the open, attach and first prompt: a
        // suspend holds the connection until the start is on its way.
        let write = try client.holdWrite(machine: machine)
        defer { withExtendedLifetime(write) {} }
        let opened = switch opening {
        case let .session(new): try await client.openSession(machine: machine, new: new)
        case let .lead(projects): try await client.openLead(machine: machine, projects: projects, firstPrompt: prompt)
        }
        let key = SessionKey(machine: machine, id: opened.session)
        // Followed before its first prompt, so its turn streams in live
        // and the session's screen finds it followed.
        starting.insert(key)
        defer { starting.remove(key) }
        watched.insert(key)
        var sent = false
        do {
            try Task.checkCancellation()
            try await client.attach(machine: machine, session: opened.session)
            try Task.checkCancellation()
            sent = true
            // UniFFI doesn't cancel the core's future, so cancelling the
            // start lets the session go; that ends the core's resend.
            try await withTaskCancellationHandler {
                try await client.prompt(machine: machine, session: opened.session, text: prompt, attachments: attachments, key: PromptKey())
            } onCancel: {
                Task { _ = try? await client.detach(machine: machine, session: opened.session) }
            }
        } catch {
            let refused = switch error as? ClientError {
            case .Daemon?, .Unsupported?, .InvalidAttachment?: true
            default: false
            }
            unwatch(key)
            if !sent || refused { await client.letGo(machine: machine, opened: opened) }
            throw error
        }
        return key
    }

    /// Stops following session `key`, which `start` followed for a screen
    /// that won't show it: the start was cancelled once its turn began.
    func unfollowStarted(_ key: SessionKey) {
        unwatch(key)
    }

    /// What `start` opens.
    enum Opening {
        case session(NewSession)
        /// A lead, reaching `projects`.
        case lead(projects: [String])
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
    /// A machine the app keeps, in `state`. Whether its daemon sends push
    /// is unknown until its first hello.
    init(_ saved: SavedMachine, state: ConnectionState) {
        self.init(id: saved.id, label: saved.label, address: saved.address, state: state, canPush: false, pushOn: saved.pushOn)
    }
}
