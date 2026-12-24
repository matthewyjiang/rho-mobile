import CryptoKit
import Foundation
import OSLog
import RhoMobileCore

/// Bound to the token, not the reusable machine ID. A crash can leave a
/// replacement token in Keychain before the machines file has caught up.
struct PushRecord: Codable, Hashable {
    enum Receipt: String, Codable { case idle, attempted, registered }
    private let fingerprint: Data?
    let redeemed: Bool
    var receipt: Receipt = .idle

    init(token: String? = nil, redeemed: Bool = false) {
        fingerprint = token.map { Data(SHA256.hash(data: Data($0.utf8))) }
        self.redeemed = redeemed
    }

    func matches(_ token: String) -> Bool {
        fingerprint == Data(SHA256.hash(data: Data(token.utf8)))
    }

    /// Whether this receipt still belongs to the same bridge credential.
    func sameCredential(as other: PushRecord) -> Bool {
        fingerprint == other.fingerprint
    }

    var cleanupDue: Bool { receipt == .registered || (redeemed && receipt == .attempted) }
}

/// A paired machine as the app keeps it: everything but its token, which
/// the Keychain keeps under `tokenAccount` (`TokenKeychain`).
struct SavedMachine: Codable, Hashable {
    /// The core's `Machine.id`, which the app made when it paired.
    let id: String
    /// What its pairing string named it.
    var label: String
    /// Its bridge's address.
    var address: String
    /// Whether this device registers for its push notifications.
    var pushOn: Bool = false
    /// The daemon's stable identity, learned when it connects or joins, so
    /// linked-machine joins skip it even before it connects in this process.
    var daemonId: String? = nil

    var pushRecord = PushRecord()
    var alternateToken = false
    var tokenAccount: String { alternateToken ? id + ".alternate" : id }

    private enum CodingKeys: String, CodingKey {
        case id, label, address, pushOn, daemonId, pushRecord, alternateToken
    }

    init(id: String, label: String, address: String, pushOn: Bool = false, daemonId: String? = nil) {
        self.id = id
        self.label = label
        self.address = address
        self.pushOn = pushOn
        self.daemonId = daemonId
    }

    /// A file from before push has no `pushOn`; it reads as off.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        address = try container.decode(String.self, forKey: .address)
        pushOn = try container.decodeIfPresent(Bool.self, forKey: .pushOn) ?? false
        daemonId = try container.decodeIfPresent(String.self, forKey: .daemonId)
        alternateToken = try container.decodeIfPresent(Bool.self, forKey: .alternateToken) ?? false
        pushRecord = try container.decodeIfPresent(PushRecord.self, forKey: .pushRecord) ?? PushRecord()
    }
}

/// The machines the app has paired, in the order it paired them: each one's
/// ID, name and address in a file in Application Support, its token in the
/// Keychain. A token never goes to the file.
enum MachineBook {
    private static let file = URL.applicationSupportDirectory.appending(path: "machines.json")
    private static let log = Logger(subsystem: "com.matthewyjiang.rho", category: "machines")

    /// The machines kept, each with what to connect it with: its token, or
    /// why there is none to read. Without a file, as after the app was
    /// deleted, whose Keychain items iOS keeps, no token is kept either. A
    /// file that reads but doesn't decode, as one a later version wrote, is
    /// set aside and counts as none, so pairing can start over; one that
    /// doesn't read, as before the first unlock, shows nothing.
    static func load() -> [(SavedMachine, Token)] {
        let machines: [SavedMachine]
        do {
            guard let read = try read() else {
                forgetOldTokens()
                return []
            }
            machines = read
        } catch is DecodingError {
            log.error("the machines file doesn't decode; setting it aside")
            do {
                try setAside()
                forgetOldTokens()
            } catch {
                log.error("setting the machines file aside failed: \(String(describing: error), privacy: .public)")
            }
            return []
        } catch {
            log.error("the machines don't load: \(String(describing: error), privacy: .public)")
            return []
        }
        return machines.map { machine in
            do throws(KeychainFailure) {
                guard let token = try TokenKeychain.token(for: machine.tokenAccount) else { return (machine, .refused(.noToken)) }
                try? PushKeychain.recover(for: machine.id, alternate: machine.alternateToken)
                var saved = machine
                if !saved.pushRecord.matches(token) { saved.pushRecord = PushRecord(token: token) }
                return (saved, .kept(token))
            } catch {
                return (machine, .refused(.keychain(error.keychainError)))
            }
        }
    }

    /// Fails when the machines file doesn't read, which `keep` won't write
    /// over: before a one-time code is spent on a machine it can't keep.
    static func checkReadable() throws {
        _ = try read()
    }

    private static func forgetOldTokens() {
        do {
            try TokenKeychain.deleteAll()
        } catch {
            log.error("forgetting old tokens failed: \(String(describing: error), privacy: .public)")
        }
        PushKeychain.deleteAll()
    }

    /// A kept machine's token, or why the app has none for it.
    enum Token {
        case kept(String)
        case refused(BridgeRefusal)
    }

    static func recordRegistration(_ record: PushRecord, machine id: String) throws {
        var machines = try read() ?? []
        guard let index = machines.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        guard machines[index].pushRecord != record else { return }
        machines[index].pushRecord = record
        try write(machines)
    }

    static func recordDaemonId(_ daemonId: String, machine id: String) throws {
        var machines = try read() ?? []
        guard let index = machines.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        guard machines[index].daemonId != daemonId else { return }
        machines[index].daemonId = daemonId
        try write(machines)
    }

    /// Keeps the machine `paired` names, with its token. One paired before
    /// at the same address keeps its ID and place, and takes the new name
    /// and token.
    static func keep(
        _ paired: PairedMachine,
        daemonId: String? = nil,
        registration: (String) -> PushRecord?
    ) throws -> SavedMachine {
        // A file that doesn't read isn't written over.
        var machines = try read() ?? []
        let index = machines.firstIndex { $0.address == paired.address }
        let id = index.map { machines[$0].id } ?? UUID().uuidString
        // An on choice is inherited only with the key it registered. One
        // revoked, or deleted while its off write failed, is no durable
        // opt-in: making a fresh key here would opt the machine back in.
        if let index { try PushKeychain.recover(for: id, alternate: machines[index].alternateToken) }
        let pushOn: Bool
        if index.map({ machines[$0].pushOn }) == true {
            pushOn = try PushKeychain.hasKey(for: id)
        } else {
            pushOn = false
        }
        let previous = index.map { machines[$0] }
        var machine = SavedMachine(
            id: id,
            label: paired.name,
            address: paired.address,
            pushOn: pushOn,
            daemonId: daemonId ?? previous?.daemonId
        )
        let before = try previous.flatMap { try TokenKeychain.token(for: $0.tokenAccount) }
        machine.pushRecord = PushRecord(token: paired.token, redeemed: paired.redeemed)
        if let previous, before == paired.token {
            machine.alternateToken = previous.alternateToken
            let existing = registration(id) ?? previous.pushRecord
            if existing.matches(paired.token) { machine.pushRecord = existing }
        } else if let previous {
            // Stage a replacement without overwriting the committed credential.
            machine.alternateToken = !previous.alternateToken
        }
        if let index {
            machines[index] = machine
        } else {
            machines.append(machine)
        }
        if before == paired.token {
            try write(machines)
            return machine
        }
        try TokenKeychain.save(paired.token, for: machine.tokenAccount)
        do {
            if let previous {
                try PushKeychain.rotate(for: id, alternate: previous.alternateToken) { try write(machines) }
            } else {
                try write(machines)
            }
        } catch {
            try? TokenKeychain.delete(machine.tokenAccount)
            throw error
        }
        if let previous { try? TokenKeychain.delete(previous.tokenAccount) }
        return machine
    }

    /// Forgets machine `id` and its token, each whatever becomes of the
    /// other.
    static func forget(_ id: String) {
        do {
            try write((read() ?? []).filter { $0.id != id })
        } catch {
            log.error("forgetting a machine failed: \(String(describing: error), privacy: .public)")
        }
        for account in [id, id + ".alternate"] {
            do {
                try TokenKeychain.delete(account)
            } catch {
                log.error("forgetting a machine's token failed: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            try PushKeychain.delete(id)
        } catch {
            log.error("forgetting a machine's push key failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Keeps `machine`'s notification choice with it.
    static func setPush(_ on: Bool, record: PushRecord, machine id: String) throws {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "fail-push-persistence") {
            throw SimulatedPersistenceFailure.simulated
        }
        #endif
        var machines = try read() ?? []
        guard let index = machines.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        machines[index].pushOn = on
        machines[index].pushRecord = record
        try write(machines)
    }

    #if DEBUG
    /// Forgets every machine and token: for the UI tests, which each start
    /// with none (`-forget-machines YES`).
    static func forgetAll() {
        try? TokenKeychain.deleteAll()
        PushKeychain.deleteAll()
        try? FileManager.default.removeItem(at: file)
    }

    /// Forgets every bridge token and keeps the machines file, so a launch
    /// lists each saved machine with no token (`-forget-tokens YES`).
    static func forgetTokens() {
        try? TokenKeychain.deleteAll()
    }
    #endif

    /// The machines in the file, or nil when there is none.
    private static func read() throws -> [SavedMachine]? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        return try JSONDecoder().decode([SavedMachine].self, from: data)
    }

    /// Sets the machines file aside as `machines.unreadable.json`.
    private static func setAside() throws {
        let aside = file.deletingLastPathComponent().appending(path: "machines.unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        try FileManager.default.moveItem(at: file, to: aside)
    }

    private static func write(_ machines: [SavedMachine]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(machines).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct SimulatedPersistenceFailure: LocalizedError {
    static let simulated = SimulatedPersistenceFailure()

    var errorDescription: String? { "simulated persistence failure" }
}
#endif
