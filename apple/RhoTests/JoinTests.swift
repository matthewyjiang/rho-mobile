import RhoMobileCore
import XCTest

final class JoinTests: XCTestCase {
    override func setUp() {
        executionTimeAllowance = 60
    }

    func testJoinOnceThroughSwiftBindings() async throws {
        let workstation = FakeMachine.startJoinOnce(name: "workstation")
        let mac = FakeMachine.startJoinOnce(name: "mac")
        let lab = FakeMachine.startJoinOnce(name: "lab-gpu")
        workstation.linkWith(other: mac)
        workstation.linkWith(other: lab)
        workstation.setLinkAsleep(other: lab)

        let clientId = UUID().uuidString
        let paired = try await pair(
            paste: workstation.pairingCode(name: "workstation"),
            deviceName: "iPhone",
            clientId: clientId
        )
        let client = Client()
        try client.connect(machine: Machine(id: "workstation", address: paired.address, token: paired.token))

        await until(client, "workstation connected") { event in
            if case let .connection(machine, _, .connected) = event, machine == "workstation" {
                return true
            }
            return nil
        }

        XCTAssertTrue(client.linksMachines(machine: "workstation"))

        _ = try await client.startJoin(machine: "workstation", deviceName: "iPhone", clientId: clientId)

        let settled: [JoinRow] = await until(client, "join settled") { event in
            guard case let .joinChanged(machine, rows) = event, machine == "workstation" else {
                return nil
            }
            let settled = rows.count == 2 && rows.allSatisfy { row in
                switch row.step {
                case .pending, .adding: false
                case .added, .notAdded: true
                }
            }
            return settled ? rows : nil
        }

        XCTAssertEqual(settled.first { $0.name == "mac" }?.step, .added)
        XCTAssertEqual(settled.first { $0.name == "lab-gpu" }?.step, .notAdded(reason: .asleep))

        let joined = client.takeJoinedMachines(machine: "workstation")
        XCTAssertEqual(joined.count, 1)
        XCTAssertEqual(joined[0].machine.name, "mac")
        XCTAssertEqual(joined[0].machine.address, mac.machine(id: "mac").address)
        XCTAssertTrue(joined[0].machine.redeemed)
        XCTAssertFalse("\(joined[0])".contains(joined[0].machine.token))

        // Dismiss clears rows.
        client.dismissJoin(machine: "workstation")
        let cleared: [JoinRow] = await until(client, "join dismissed") { event in
            guard case let .joinChanged(machine, rows) = event, machine == "workstation", rows.isEmpty else {
                return nil
            }
            return rows
        }
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertTrue(client.joinRows(machine: "workstation").isEmpty)
    }

    func testRememberedDaemonIdSkipsUnconnectedMachine() async throws {
        let workstation = FakeMachine.startJoinOnce(name: "workstation")
        let already = FakeMachine.startJoinOnce(name: "already")
        let mac = FakeMachine.startJoinOnce(name: "mac")
        workstation.linkWith(other: already)
        workstation.linkWith(other: mac)

        let clientId = UUID().uuidString

        // Learn `already`'s daemon ID from a prior session.
        let first = Client()
        let alreadyPaired = try await pair(
            paste: already.pairingCode(name: "already"),
            deviceName: "iPhone",
            clientId: clientId
        )
        try first.connect(machine: Machine(id: "already", address: alreadyPaired.address, token: alreadyPaired.token))
        await until(first, "already connected") { event in
            if case let .connection(machine, _, .connected) = event, machine == "already" {
                return true
            }
            return nil
        }
        let persistedId = try XCTUnwrap(first.machineDaemonId(machine: "already"))

        // Fresh client simulates relaunch where `already` has not connected yet.
        let client = Client()
        client.rememberDaemonId(machine: "already", daemonId: persistedId)

        let paired = try await pair(
            paste: workstation.pairingCode(name: "workstation"),
            deviceName: "iPhone",
            clientId: clientId
        )
        try client.connect(machine: Machine(id: "workstation", address: paired.address, token: paired.token))
        await until(client, "workstation connected") { event in
            if case let .connection(machine, _, .connected) = event, machine == "workstation" {
                return true
            }
            return nil
        }

        let initial = try await client.startJoin(
            machine: "workstation",
            deviceName: "iPhone",
            clientId: clientId
        )
        XCTAssertFalse(initial.contains { $0.name == "already" })
        XCTAssertTrue(initial.contains { $0.name == "mac" })
    }

    @discardableResult
    private func until<T>(_ client: Client, _ what: String, match: (ClientEvent) -> T?) async -> T {
        while true {
            let event = await client.nextEvent()
            if let value = match(event) { return value }
        }
    }
}
