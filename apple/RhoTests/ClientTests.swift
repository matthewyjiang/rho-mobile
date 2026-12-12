import RhoMobileCore
import XCTest

/// The Rust core through its Swift bindings, end to end in the Simulator:
/// rho-ui-core's fake daemon behind its fake bridge runs in this process
/// (`FakeMachine`, only in a `--test-support` build of the XCFramework),
/// and the real `Client` reaches it over a WebSocket with the token handed
/// in, as the app reaches a machine.
final class ClientTests: XCTestCase {
    @MainActor
    func testPairingIdentitySurvivesReopeningAndPairingAgain() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = root.appending(path: "phone")
        let first = try PairingIdentity.clientId(in: phone)
        let tablet = try PairingIdentity.clientId(in: root.appending(path: "tablet"))
        XCTAssertTrue(first != tablet)
        let fake = FakeMachine.start()
        let machine = try await pair(paste: fake.pairingCode(name: "devbox"), deviceName: "Phone", clientId: first)
        let next = try PairingIdentity.clientId(in: phone)
        XCTAssertTrue(next == first)
        let again = try await pair(paste: fake.pairingCode(name: "devbox"), deviceName: "Phone", clientId: next)
        XCTAssertTrue(machine.address == again.address && machine.token != again.token)
    }

    override func setUp() {
        executionTimeAllowance = 60
    }

    /// Connect, get the session list, attach, prompt, answer the approval,
    /// and see the timeline stream to the reply, under a timed turn.
    func testConnectListPromptAndStream() async throws {
        let fake = FakeMachine.start()
        let client = Client()
        try client.connect(machine: fake.machine(id: "devbox"))

        let rows = await until(client, "a session list") { event -> [ListRow]? in
            guard case let .sessionsChanged(list) = event, !list.rows.isEmpty else { return nil }
            return list.rows
        }
        XCTAssertTrue(rows.contains { $0.id == "s1" && $0.machine == "devbox" }, "\(rows)")

        try await client.attach(machine: "devbox", session: "s1")
        let resume = await until(client, "the replay") { event -> Resume? in
            guard case let .timelineReplaced(_, session, resume, _) = event, session == "s1" else {
                return nil
            }
            return resume
        }
        XCTAssertEqual(resume, .reset)

        try await client.prompt(machine: "devbox", session: "s1", text: "list files", attachments: [], key: PromptKey())
        XCTAssertEqual(fake.prompts(session: "s1"), 1)

        let input = await until(client, "the approval") { event -> InputPrompt? in
            guard case let .inputAsked(_, _, input) = event else { return nil }
            return input
        }
        XCTAssertEqual(input.title, "Run `ls`?")
        guard case let .choices(choices, _, _) = input.form else {
            return XCTFail("an approval is answered by choosing: \(input.form)")
        }
        XCTAssertEqual(choices.first?.id, "allow-once")
        try await client.answer(
            machine: "devbox", session: "s1", input: input.id,
            reply: .choice(id: "allow-once", text: "")
        )

        var streamed = 0
        var timeline: SessionTimeline?
        while timeline == nil {
            switch await client.nextEvent() {
            case .timelineChanged:
                streamed += 1
            case .turnChanged(_, _, .idle):
                timeline = try client.timeline(machine: "devbox", session: "s1")
            default:
                break
            }
        }
        guard let timeline, case let .agent(_, reply) = timeline.rows.last else {
            return XCTFail("the timeline ends in the reply: \(String(describing: timeline))")
        }
        XCTAssertEqual(reply, "you chose allow_once")
        XCTAssertGreaterThan(streamed, 0, "rows streamed in as they changed")
        guard let turn = timeline.turns.last, let took = turn.took else {
            return XCTFail("the turn has the daemon's time: \(timeline.turns)")
        }
        XCTAssertNotNil(turn.working, "its command folds")
        XCTAssertFalse(tookText(took: took).isEmpty)
    }

    /// A token the bridge doesn't know is refused, and says why.
    func testARefusedTokenSaysSo() async throws {
        let fake = FakeMachine.start()
        let client = Client()
        let known = fake.machine(id: "devbox")
        let revoked = known.token.replacingOccurrences(of: "0a", with: "0b")
        try client.connect(machine: Machine(id: "devbox", address: known.address, token: revoked))
        let failure = await until(client, "a refusal") { event -> ConnectionFailure? in
            guard case let .connection(_, _, .failed(failure)) = event else { return nil }
            return failure
        }
        XCTAssertEqual(failure, .refused(.token))
        XCTAssertThrowsError(
            try client.connect(machine: Machine(id: "x", address: known.address, token: "rho-ui"))
        )
    }

    /// Describing a machine or a reply, as a log line or a failed assertion
    /// does, leaves out its token or secret.
    func testDescriptionsLeaveSecretsOut() {
        let token = "rho_daemon_" + String(repeating: "0a", count: 32)
        let machine = Machine(id: "devbox", address: "wss://devbox/ws", token: token)
        XCTAssertFalse("\(machine)".contains(token), "\(machine)")
        XCTAssertTrue("\(machine)".contains("devbox"), "\(machine)")
        let reply = InputReply.secret(value: "hunter2")
        XCTAssertFalse("\(reply)".contains("hunter2"), "\(reply)")
    }
}

/// Reads the client's events until `pick` returns one. A test that waits
/// too long fails on its time allowance (`xcodebuild test
/// -test-timeouts-enabled YES`): a UniFFI future can't be cancelled, so a
/// timeout raced in Swift would leave `nextEvent()` waiting regardless.
private func until<T>(
    _ client: Client,
    _ what: String,
    _ pick: (ClientEvent) -> T?
) async -> T {
    while true {
        if let found = pick(await client.nextEvent()) { return found }
    }
}
