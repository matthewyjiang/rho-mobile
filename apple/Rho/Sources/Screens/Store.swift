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
    /// No entry until the first read of this connection, even when an
    /// earlier connection left rows on screen.
    var listStates: [String: ListState]
    /// An address paired again keeps its ID. Ignore the old pairing's
    /// queued events through the client's ordered removal acknowledgement.
    @ObservationIgnored private var retiring: [String: Int] = [:]
    /// The timeline of each session a screen shows, once the client
    /// attached it.
    var timelines: [SessionKey: LoadedTimeline]
    enum History: Equatable { case loading, failed, moved, joined(UInt64), rewind(UUID) }
    private(set) var history: [SessionKey: History] = [:]
    #if DEBUG
    var mockHistory: ((UInt64) throws -> LoadedTimeline)?
    #endif
    /// Why a session a screen shows stopped being followed, until it is
    /// again.
    var detached: [SessionKey: DetachReason]
    /// A detach revokes writes, not a screen's pending request to follow.
    private struct Follow {
        let id = UUID()
        var writeID: UUID?
        var attaching: Task<Void, Never>?
    }
    private var follows: [SessionKey: Follow] = [:]
    /// Screens can reopen before the listener consumes the old follow's events.
    @ObservationIgnored private var closing: [SessionKey: UUID] = [:]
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
        timelines: [SessionKey: LoadedTimeline] = [:],
        detached: [SessionKey: DetachReason] = [:],
        devices: [String: DeviceList] = [:],
        agents: [SessionKey: AgentsListing] = [:],
        startChoices: [String: StartChoices] = [:],
        folders: [String: [String: Folders]] = [:],
        clock: Date? = nil,
        pictures: Pictures = Pictures { _ in throw CancellationError() }
    ) {
        self.machines = machines
        self.list = list
        listStates = Dictionary(uniqueKeysWithValues: machines.map { ($0.id, .current) })
        self.timelines = timelines
        self.detached = detached
        self.devices = devices
        self.agents = agents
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
        case let .machineRemoved(machine):
            if let count = retiring[machine] {
                retiring[machine] = count == 1 ? nil : count - 1
            }
        case let .connection(machine, state):
            guard retiring[machine] == nil else { return }
            listStates[machine] = nil
            set(state, of: machine)
        case let .sessionsChanged(list):
            // It comes again unchanged when only a followed session's
            // agents did.
            let current = retiring.isEmpty ? list : client?.sessions() ?? list
            if self.list != current { self.list = current }
            for key in watched { readAgents(key) }
        case let .sessionListState(machine, state):
            guard retiring[machine] == nil, self.machine(machine) != nil else { return }
            listStates[machine] = state
        case let .timelineReplaced(machine, session, resume, timeline):
            // A `.tail` or a `.reset`, the whole timeline comes again.
            let key = SessionKey(machine: machine, id: session)
            guard retiring[machine] == nil, follows[key] != nil else { return }
            if resume == .reset || resume == .rewind {
                // Entries may have gone or moved while the app was away.
                pictures.forgetEntries(in: key, from: 0)
            }
            history[key] = resume == .rewind ? .rewind(UUID()) : nil
            timelines[key] = LoadedTimeline(timeline)
            detached[key] = nil
            if follows[key]?.writeID == nil { follows[key]?.writeID = UUID() }
            // A reconnect attaches the session again; what a cut-off read
            // couldn't fetch may be read now.
            pictures.retryUnread(in: key)
        case let .timelinePrepended(machine, session, page):
            let key = SessionKey(machine: machine, id: session)
            guard watched.contains(key), timelines[key]?.earlier == page.key else { return }
            timelines[key]?.prepend(page)
            history[key] = .joined(page.key)
        case let .timelineChanged(machine, session, change):
            let key = SessionKey(machine: machine, id: session)
            guard retiring[machine] == nil, follows[key] != nil else { return }
            if let entry = change.truncatedEntry {
                pictures.forgetEntries(in: key, from: entry)
            }
            if timelines[key]?.apply(change) == false {
                // A change was missed: take the client's timeline whole.
                if let whole = try? client?.timeline(machine: machine, session: session) { timelines[key] = LoadedTimeline(whole) }
            }
        case let .turnChanged(machine, session, state):
            let key = SessionKey(machine: machine, id: session)
            guard retiring[machine] == nil, follows[key] != nil else { return }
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
            guard retiring[machine] == nil, follows[key] != nil else { return }
            history[key] = nil
            detached[key] = reason
            follows[key]?.writeID = nil
        }
    }

    private func set(_ state: ConnectionState, of machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].state = state
        if state.isConnected {
            // A capability, not a connection state: a cut keeps the last
            // hello's answer until the next one.
            machines[index].steersWithAttachments = client?.steersWithAttachments(machine: machine) == true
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
        guard closing[key] == nil else { return }
        follows[key] = Follow()
        readAgents(key)
        attach(key)
    }

    /// Reads session `key`'s agents, which change only as a list comes.
    private func readAgents(_ key: SessionKey) {
        guard let client else { return }
        let read = client.agents(machine: key.machine, session: key.id)
        if agents[key] != read { agents[key] = read }
    }

    func loadEarlier(_ key: SessionKey) {
        guard let page = timelines[key]?.earlier, history[key] != .loading else { return }
        history[key] = .loading
        let watch = follows[key]?.id
        Task {
            guard follows[key]?.id == watch else { return }
            do {
                #if DEBUG
                if let mockHistory {
                    timelines[key] = try mockHistory(page)
                    history[key] = .joined(page)
                    return
                }
                #endif
                // Only the ordered event stream installs a successful response.
                try await client?.loadEarlier(machine: key.machine, session: key.id, key: page)
            } catch ClientError.HistoryMoved {
                if follows[key]?.id == watch, timelines[key]?.earlier == page, history[key] == .loading { history[key] = .moved }
            } catch {
                if follows[key]?.id == watch, timelines[key]?.earlier == page, history[key] == .loading { history[key] = .failed }
            }
        }
    }

    /// Stops following session `key`, which no screen shows any more.
    private func unwatch(_ key: SessionKey) {
        guard let client else { return }
        watched.remove(key)
        let follow = follows.removeValue(forKey: key)
        timelines[key] = nil
        history[key] = nil
        agents[key] = nil
        detached[key] = nil
        pictures.forget(key)
        guard let follow else { return }
        closing[key] = follow.id
        Task {
            // Order the detach after an attach already on its way, then
            // drain even an event already handed to the Swift listener.
            await follow.attaching?.value
            guard closing[key] == follow.id else { return }
            await client.endFollow(machine: key.machine, session: key.id)
            guard closing[key] == follow.id else { return }
            closing[key] = nil
            if watched.contains(key) { watch(key) }
        }
    }

    /// Asks the client to follow `key` while a screen shows it. The client
    /// keeps it wanted while its machine is offline and attaches it when it
    /// connects.
    private func attach(_ key: SessionKey) {
        guard let client, let watch = follows[key]?.id, detached[key] != .deleted else { return }
        follows[key]?.attaching = Task {
            guard follows[key]?.id == watch else { return }
            do {
                try await client.attach(machine: key.machine, session: key.id)
            } catch {
                if follows[key]?.id == watch {
                    detached[key] = .failed(message: words(of: error))
                }
            }
        }
    }

    // MARK: Background and foreground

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

    /// Turns notifications from `machine` on or off.
    func setPush(_ on: Bool, machine: String) {
        guard let index = machines.firstIndex(where: { $0.id == machine }) else { return }
        machines[index].pushOn = on
    }

    /// Pairs with the machine `pairing` names, as pasted or scanned, this
    /// device going by `deviceName`, keeps it, and connects to it.
    func pair(_ pairing: String, deviceName: String) async throws(PairProblem) {
        guard let client else { return }
        let clientId: String
        do {
            try MachineBook.checkReadable()
            clientId = pairingNeedsClientId(paste: pairing) ? try PairingIdentity.clientId() : ""
        } catch {
            throw .notKept(error.localizedDescription)
        }
        let paired: PairedMachine
        do {
            paired = try await RhoMobileCore.pair(
                paste: pairing, deviceName: deviceName, clientId: clientId
            )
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
            retire(saved.id)
            machines[index] = summary
        } else {
            machines.append(summary)
        }
        connect(Machine(id: saved.id, address: saved.address, token: paired.token), with: client)
    }

    /// Forgets `machine`, its token and its sessions, and disconnects it.
    func remove(machine: String) {
        machines.removeAll { $0.id == machine }
        retire(machine)
        if client != nil { MachineBook.forget(machine) }
    }

    private func retire(_ machine: String) {
        listStates[machine] = nil
        for key in watched where key.machine == machine {
            watched.remove(key)
            pictures.forget(key)
        }
        history = history.filter { $0.key.machine != machine }
        devices[machine] = nil
        timelines = timelines.filter { $0.key.machine != machine }
        closing = closing.filter { $0.key.machine != machine }
        follows = follows.filter { $0.key.machine != machine }
        detached = detached.filter { $0.key.machine != machine }
        agents = agents.filter { $0.key.machine != machine }
        guard let client else { return }
        retiring[machine, default: 0] += 1
        client.remove(id: machine)
        list = client.sessions()
    }

    // MARK: The session list

    func hasCurrentList(_ machine: String) -> Bool {
        self.machine(machine)?.state.isConnected == true && listStates[machine] == .current
    }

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

    struct SessionWrite: Equatable {
        let key: SessionKey
        fileprivate let id: UUID?
    }

    func write(for key: SessionKey) -> SessionWrite? {
        guard detached[key] == nil, client == nil || follows[key]?.writeID != nil else { return nil }
        return SessionWrite(key: key, id: follows[key]?.writeID)
    }

    private func validate(_ action: SessionWrite) throws {
        guard write(for: action.key) == action else { throw ClientError.NotAttached(session: action.key.id) }
    }

    /// Sends `text` and its attachments to session `key`: a steer while
    /// its turn runs, else a prompt, which returns once its turn began. The
    /// client sends one again after a cut, until the daemon acks it, the
    /// machine fails, or the session leaves the stack.
    func send(_ text: String, attachments: [OutgoingAttachment] = [], to action: SessionWrite) async throws {
        try validate(action)
        let key = action.key
        guard let client else { return }
        if timelines[key]?.state.runningTurn != nil {
            try await client.steer(machine: key.machine, session: key.id, text: text, attachments: attachments)
        } else {
            try await client.prompt(machine: key.machine, session: key.id, text: text, attachments: attachments, key: PromptKey())
        }
        try validate(action)
    }

    /// Stops session `key`'s running turn.
    func stop(_ action: SessionWrite) async throws {
        try validate(action)
        let key = action.key
        guard let client else { return }
        try await client.stop(machine: key.machine, session: key.id)
    }

    /// Answers request `input` of session `key` with `reply`, returning
    /// once the daemon took it, or found it closed already; the request
    /// then closes, as the client's `inputResolved` says. Going to the
    /// background waits for it; one a connection cuts off goes again, as
    /// the daemon treats answering one already closed as done. The
    /// mockups' request closes at once, as if the daemon took it.
    func answer(_ action: SessionWrite, input: InputPrompt, _ reply: InputReply) async throws {
        try validate(action)
        let key = action.key
        guard timelines[key]?.inputs.contains(input) == true else { throw ClientError.UnknownInput(input: input.id) }
        guard let client else {
            timelines[key]?.inputs.removeAll { $0 == input }
            return
        }
        try await client.answer(machine: key.machine, session: key.id, input: input.id, reply: reply)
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
        follows[key] = Follow()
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
    /// A machine the app keeps, in `state`. Nothing tells the app yet
    /// whether a machine can notify (M7).
    init(_ saved: SavedMachine, state: ConnectionState) {
        self.init(id: saved.id, label: saved.label, address: saved.address, state: state, canPush: false)
    }
}
