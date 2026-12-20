import RhoMobileCore
import XCTest

/// Push registration as the user controls it, in the ordinary app, against
/// rho-ui-core's fake daemon. The Simulator can't register with APNs, so
/// the app takes `-push-token` here and the daemon sees the same hex token
/// a device build would supply; `-push-permission granted` bypasses only
/// Springboard's prompt, which XCTest can't drive reliably.
@MainActor
final class PushUITests: XCTestCase {
    private let token = String(repeating: "0123456789abcdef", count: 4)

    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    func testDraftSurvivesRemovalBelowNotification() {
        checkShiftedDraft(repair: false)
    }

    func testDraftSurvivesRePairingBelowNotification() {
        checkShiftedDraft(repair: true)
    }

    func testDismissingTheLastScreenDiscardsItsUnsentDraft() {
        withFakeMachine { fake in
            let app = follow(fake)
            compose(app, "discard this")
            attachImage(app)
            app.navigationBars.buttons.firstMatch.tap()
            eventually("the session was dismissed") { fake.followers(session: "s1") == 0 }
            openSession(app, titled: "first")
            XCTAssertTrue(app.textFields["Composer"].waitForExistence(timeout: wait), "the composer reopened")
            XCTAssertNotEqual(app.textFields["Composer"].value as? String, "discard this")
            XCTAssertFalse(app.buttons["Remove Pasted image"].exists)
        }
    }

    private func attachImage(_ app: XCUIApplication) {
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        app.buttons["Attach"].tap()
        app.buttons["Paste"].tap()
        XCTAssertTrue(app.buttons["Remove Pasted image"].waitForExistence(timeout: wait), "the image joined the draft")
    }

    private func checkShiftedDraft(repair: Bool) {
        let first = FakeMachine.start()
        let second = FakeMachine.start()
        defer { withExtendedLifetime((first, second)) {} }
        let app = XCUIApplication()
        launchPush(app, extra: ["-forget-machines", "YES", "-test-push-navigation", "YES"])
        pair(app, first.pairingCode(name: "devbox"))
        pairingClosed(app)
        let composer = app.textFields["Composer"]
        let removeImage = app.buttons["Remove Pasted image"]

        func notify(_ name: String) {
            let button = app.buttons["Notify \(name)"]
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: wait), "the notification can open")
            button.tap()
        }

        notify("fallback")
        pairAgain(app, second.pairingCode(name: "laptop"))
        app.navigationBars.buttons.firstMatch.tap()
        notify("devbox")
        eventually("devbox follows first") { first.followers(session: "s1") == 1 }
        compose(app, "private devbox draft")
        attachImage(app)
        notify("laptop")
        eventually("laptop follows its own first") { second.followers(session: "s1") == 1 }
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "laptop composer")
        XCTAssertFalse(removeImage.exists, "a different machine starts empty")
        compose(app, "laptop draft")
        attachImage(app)
        notify("fallback")
        if repair {
            pairAgain(app, first.pairingCode(name: "devbox"))
        } else {
            app.staticTexts["devbox"].tap()
            app.buttons["Remove"].firstMatch.tap()
            app.sheets["Remove devbox?"].buttons["Remove"].tap()
        }
        eventually("the original subscription is gone") { first.followers(session: "s1") == 0 }
        XCTAssertTrue(app.navigationBars["Machines"].waitForExistence(timeout: wait), "back at Machines")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "back at laptop")
        XCTAssertEqual(composer.value as? String, "laptop draft")
        XCTAssertTrue(removeImage.exists, "the image stayed with the shifted draft")
        let send = app.buttons["Send"]
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: wait), "the draft can be sent")
        send.tap()
        eventually("laptop got the draft") { second.prompts(session: "s1") == 1 }
        XCTAssertTrue(app.staticTexts["laptop draft"].waitForExistence(timeout: wait), "the sent text")
        XCTAssertTrue(app.buttons["Attached image"].waitForExistence(timeout: wait), "the sent attachment")
        XCTAssertTrue(removeImage.waitForNonExistence(timeout: wait), "sending cleared the image")
        if !repair {
            notify("fallback")
            pairAgain(app, first.pairingCode(name: "devbox"))
            app.navigationBars.buttons.firstMatch.tap()
        }
        notify("devbox")
        eventually("the new devbox follows first") { first.followers(session: "s1") == 1 }
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "the replacement composer")
        XCTAssertNotEqual(composer.value as? String, "private devbox draft")
        XCTAssertFalse(removeImage.exists, "the old pairing's image is gone")
        XCTAssertFalse(app.buttons["Send"].isEnabled, "the replacement has nothing to send")
    }

    /// A machine whose daemon names push shows Notifications. Turning it on
    /// registers this device in the Debug build's sandbox environment;
    /// turning it off unregisters.
    func testNotificationsToggleRegistersAndUnregisters() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered: \(app.debugDescription)")

        let reader = try await connectedReader(fake)
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        tap(toggle)
        eventually("the toggle is off") { toggle.value as? String == "0" }
        await eventuallyAsync("the device unregisters") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.isEmpty
        }
    }

    /// Pasting the same reusable pairing string again keeps the device
    /// credential. That reconnect must not unregister the confirmed
    /// registration: an alert sent before the replacement registers again
    /// would otherwise be missed.
    func testSameCredentialRePairKeepsPushRegistration() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let reader = try await connectedReader(fake)
        let app = launchWithPush()
        let paste = fake.pairing(name: "devbox")
        pair(app, paste)
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        app.navigationBars.buttons.firstMatch.tap()
        // Watch the daemon across the replacement, not after it: a mistaken
        // unregister can be followed by a fresh register before the machine
        // screen is open again. Detached so the pairing taps, which occupy
        // the main actor, cannot pause the reads.
        let watch = Task.detached {
            let deadline = Date.now.addingTimeInterval(12)
            var read = false
            var dropped = false
            repeat {
                if let devices = try? await reader.devices(machine: "reader") {
                    read = true
                    if !devices.devices.contains(where: { $0.push == .sandbox }) {
                        dropped = true
                    }
                }
                await Task.yield()
            } while Date.now < deadline
            return (read, dropped)
        }
        pairAgain(app, paste)
        let row = app.staticTexts["devbox"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "the machine is listed again")
        row.tap()
        expectConnected(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered again")
        XCTAssertEqual(toggle.value as? String, "1", "the saved choice stays on")
        let observed = await watch.value
        XCTAssertTrue(observed.0, "the devices were read")
        XCTAssertFalse(observed.1, "same-credential re-pair unregistered push")
    }

    /// Denied permission blocks delivery, not editing the saved choice.
    func testDeniedPermissionDoesNotRegister() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush(permission: "denied")
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")

        let reader = try await connectedReader(fake)
        tap(toggle)
        await assertNoRegistration(reader, "denied permission registered")
        XCTAssertEqual(toggle.value as? String, "1", "the switch shows the saved choice")
    }

    func testSavedOnCanBeDisabledBeforeTheFirstHello() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let reader = try await connectedReader(fake)
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        tap(toggle)
        expectRecorded(app)

        launchPush(app, extra: ["-test-push-offline", "YES"])
        openMachine(app, "devbox")
        XCTAssertTrue(toggle.waitForExistence(timeout: wait))
        XCTAssertEqual(toggle.value as? String, "1")
        tap(toggle)
        XCTAssertTrue(toggle.waitForNonExistence(timeout: wait), "no new opt-in before a hello")
        let offline = await pushRegistration(reader)
        XCTAssertTrue(offline.read && offline.environments.contains(.sandbox))

        launchPush(app)
        openMachine(app, "devbox")
        expectConnected(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: wait))
        XCTAssertEqual(toggle.value as? String, "0")
        await eventuallyAsync("offline opt-out reached the daemon") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.isEmpty
        }
    }

    func testPermissionRestorationRegistersOnlyMachinesStillEnabled() async throws {
        let first = FakeMachine.start()
        let second = FakeMachine.start()
        defer { withExtendedLifetime((first, second)) {} }
        let devbox = try await connectedReader(first)
        let laptop = try await connectedReader(second)
        let app = launchWithPush()
        let toggle = app.switches["Notifications"]
        let settings = app.descendants(matching: .any).matching(identifier: "Settings").firstMatch

        func openFromMachines(_ label: String) {
            let row = app.staticTexts[label]
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: wait), "the machine is listed")
            row.tap()
            expectConnected(app)
        }

        func restart(_ permission: String) {
            launchPush(app, permission: permission)
            openMachine(app, "devbox")
            expectConnected(app)
        }

        func expectSwitch(_ value: String) {
            XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
            eventually("the saved notification choice is shown") { toggle.value as? String == value }
        }

        pair(app, first.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectSwitch("0")
        tap(toggle)
        expectSwitch("1")
        expectRecorded(app)
        app.navigationBars.buttons.firstMatch.tap()
        pairAgain(app, second.pairingCode(name: "laptop"))
        openFromMachines("laptop")
        expectSwitch("0")
        tap(toggle)
        expectSwitch("1")
        expectRecorded(app)
        await eventuallyAsync("both devices register") {
            let a = await pushRegistration(devbox)
            let b = await pushRegistration(laptop)
            return a.environments == [.sandbox] && b.environments == [.sandbox]
        }

        restart("denied")
        expectSwitch("1")
        XCTAssertTrue(settings.waitForExistence(timeout: wait), "Settings is available while denied")
        await eventuallyAsync("denial unregisters both devices") {
            let a = await pushRegistration(devbox)
            let b = await pushRegistration(laptop)
            return a.read && b.read && a.environments.isEmpty && b.environments.isEmpty
        }
        tap(toggle)
        expectSwitch("0")
        app.navigationBars.buttons.firstMatch.tap()
        openFromMachines("laptop")
        expectSwitch("1")

        restart("denied")
        expectSwitch("0")
        app.navigationBars.buttons.firstMatch.tap()
        openFromMachines("laptop")
        expectSwitch("1")
        await assertNoRegistration(laptop, "the enabled machine registered while denied")

        restart("granted")
        expectSwitch("0")
        app.navigationBars.buttons.firstMatch.tap()
        openFromMachines("laptop")
        expectSwitch("1")
        XCTAssertFalse(settings.exists, "Settings is only needed while denied")
        await eventuallyAsync("only the enabled device resumes") {
            let registration = await pushRegistration(laptop)
            return registration.environments == [.sandbox]
        }
        await assertNoRegistration(devbox, "the disabled machine registered after permission returned")
    }

    /// A device revoked elsewhere loses its push intent and key locally,
    /// but not its machine. Re-pairing the same machine then connects
    /// without silently registering again.
    func testTokenRefusalRetiresPushAcrossRePairing() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
        let reader = try await connectedReader(fake)
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        let phone = await phoneDeviceName(reader)
        try await reader.revokeDevice(machine: "reader", name: phone)
        launchPush(app)
        openMachine(app, "devbox")
        let refused = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "The bridge refused this device's token. Pair again.")
        ).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: wait), "the machine stays listed after restart")

        app.navigationBars.buttons.firstMatch.tap()
        pairAgain(app, fake.pairingCode(name: "devbox"))
        let row = app.staticTexts["devbox"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "the machine is listed again")
        row.tap()
        expectConnected(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered again")
        XCTAssertEqual(toggle.value as? String, "0", "the retired intent stays off")

        await assertNoRegistration(reader, "the retired intent registered again")
    }

    /// A choice whose write fails stays as it was on screen and in the
    /// file: a failed off never becomes off only after a restart.
    func testFailedPushChoicePersistenceStaysVisibleAcrossRestart() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let reader = try await connectedReader(fake)
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        launchPush(app, extra: ["-fail-push-persistence", "YES"])
        openMachine(app, "devbox")
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered again")
        tap(toggle)
        XCTAssertTrue(
            app.staticTexts["simulated persistence failure"].waitForExistence(timeout: wait),
            "the failed write is shown"
        )
        XCTAssertEqual(toggle.value as? String, "1", "the visible choice doesn't change")

        launchPush(app)
        openMachine(app, "devbox")
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered after restart")
        XCTAssertEqual(toggle.value as? String, "1", "the persisted choice doesn't change")
    }

    /// Token revocation can delete the push key while its off write fails.
    /// Pairing the machine again must not treat the stale file's on choice
    /// as a durable opt-in and register a fresh key.
    func testFailedRetirePersistenceDoesNotReOptInOnRePairing() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
        let reader = try await connectedReader(fake)
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        let phone = await phoneDeviceName(reader)
        try await reader.revokeDevice(machine: "reader", name: phone)
        launchPush(app, extra: ["-fail-push-persistence", "YES"])
        openMachine(app, "devbox")
        let refused = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "The bridge refused this device's token. Pair again.")
        ).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: wait), "the token refusal retires the key")

        app.navigationBars.buttons.firstMatch.tap()
        pairAgain(app, fake.pairingCode(name: "devbox"))
        let row = app.staticTexts["devbox"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "the machine is listed again")
        row.tap()
        expectConnected(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered again")
        XCTAssertEqual(toggle.value as? String, "0", "a keyless stale intent is not inherited")
        XCTAssertFalse(app.staticTexts["simulated persistence failure"].exists, "the old pairing’s error is gone")
        await assertNoRegistration(reader, "a keyless stale intent registered again")
    }

    /// Re-pairing before APNs answers makes a distinct bridge device that
    /// cannot move the old registration. The old device's own connection
    /// retires it; turning the new choice off then has nothing extra to do.
    func testRePairBeforeTokenRetiresOldRegistration() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let reader = try await connectedReader(fake)
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered")
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the first device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.contains(.sandbox)
        }

        expectRecorded(app)
        launchPush(app, awaitingToken: true)
        openMachine(app, "devbox")
        expectConnected(app)
        app.navigationBars.buttons.firstMatch.tap()
        pairAgain(app, fake.pairingCode(name: "devbox"))
        let row = app.staticTexts["devbox"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "the machine is listed again")
        row.tap()
        expectConnected(app)

        await eventuallyAsync("the replaced device unregisters") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environments.isEmpty
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered again")
        XCTAssertEqual(toggle.value as? String, "1", "the keyed choice is inherited")
        tap(toggle)
        eventually("the toggle is off") { toggle.value as? String == "0" }
        await assertNoRegistration(reader, "the replacement or old device registered")
    }

    /// A daemon that doesn't name push, though it still serves devices,
    /// offers no Notifications row.
    func testNotificationsToggleIsAbsentWherePushIsNotSetUp() {
        let fake = FakeMachine.startWithoutPush()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairingCode(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        XCTAssertFalse(app.switches["Notifications"].waitForExistence(timeout: 2), "push is not offered")
    }

    /// The ordinary app with a push token injected, paired afresh.
    private func launchWithPush(permission: String = "granted") -> XCUIApplication {
        let app = XCUIApplication()
        launchPush(app, permission: permission, extra: ["-forget-machines", "YES"])
        return app
    }

    private func expectRecorded(_ app: XCUIApplication) {
        let recorded = app.descendants(matching: .any).matching(identifier: "push-recorded").firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: wait), "the app recorded registration before restart")
    }

    private func launchPush(
        _ app: XCUIApplication, permission: String = "granted", awaitingToken: Bool = false, extra: [String] = []
    ) {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: wait), "the running app terminated")
        app.launchArguments = ["-push-permission", permission] + extra
        if !awaitingToken { app.launchArguments += ["-push-token", token] }
        app.launch()
    }

    /// Taps the switch itself. SwiftUI's row exposes an outer accessibility
    /// switch whose centre is its label; tapping that never reaches the
    /// control at the row's trailing end.
    private func tap(_ toggle: XCUIElement) {
        let control = toggle.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
    }

    /// A connected second client on the bridge's first token, which can
    /// list and revoke the phone's device.
    private func connectedReader(_ fake: FakeMachine) async throws -> Client {
        let reader = Client()
        try reader.connect(machine: fake.machine(id: "reader"))
        while true {
            if case let .connection(_, _, state) = await reader.nextEvent(), state == .connected {
                return reader
            }
        }
    }

    /// The phone's token name as the bridge lists it. The bridge normalizes
    /// the device name (`iPhone 17` to `iPhone-17`), so the test reads the
    /// daemon's name rather than reproducing that rule.
    private func phoneDeviceName(_ client: Client) async -> String {
        let deadline = Date.now.addingTimeInterval(wait)
        while Date.now < deadline {
            if let devices = try? await client.devices(machine: "reader"),
               let phone = devices.devices.first(where: { $0.name != "rho-ui" })?.name {
                return phone
            }
            await Task.yield()
        }
        XCTFail("the phone is listed")
        return "missing"
    }

    /// Every registration as a second client on the same bridge lists it.
    /// Only the phone registers in these tests. `read` is false while a
    /// read is still starting, so an unread registration doesn't pass as
    /// an unregister.
    private func pushRegistration(_ client: Client) async -> (read: Bool, environments: [PushEnvironment]) {
        guard let devices = try? await client.devices(machine: "reader") else { return (false, []) }
        return (true, devices.devices.compactMap(\.push))
    }

    /// A negative registration assertion has to observe the daemon for a
    /// short window: none can otherwise pass before a mistaken write would
    /// have reached it. At least one successful read must stand in it.
    private func assertNoRegistration(_ client: Client, _ failure: String) async {
        let deadline = Date.now.addingTimeInterval(2)
        var read = false
        repeat {
            let registration = await pushRegistration(client)
            if registration.read {
                read = true
                XCTAssertTrue(registration.environments.isEmpty, failure)
            }
            await Task.yield()
        } while Date.now < deadline
        XCTAssertTrue(read, "the devices were read")
    }

    /// Pairs again from the Machines list, where a machine is already
    /// paired and the toolbar's Pair button replaces the empty state's.
    private func pairAgain(_ app: XCUIApplication, _ pairing: String) {
        let open = app.buttons["Pair"]
        XCTAssertTrue(open.waitForExistence(timeout: wait), "the Machines list")
        open.tap()
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: wait), "the pairing sheet")
        UIPasteboard.general.string = pairing
        let paste = app.buttons["Paste"]
        XCTAssertTrue(paste.wait(for: \.isHittable, toEqual: true, timeout: wait), "the paste control")
        paste.tap()
        // The Machines toolbar's Pair button remains in the hierarchy under
        // the sheet, so the sheet's submit control needs its identifier.
        let pair = app.buttons["pair-submit"]
        XCTAssertTrue(pair.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the pasted string")
        pair.tap()
        pairingClosed(app)
    }

    /// `eventually` for an asynchronous read, yielding rather than timing a
    /// fixed sleep.
    private func eventuallyAsync(_ what: String, _ condition: () async -> Bool) async {
        let deadline = Date.now.addingTimeInterval(wait)
        while await !condition() {
            guard Date.now < deadline else {
                XCTFail("timed out waiting: \(what)")
                return
            }
            await Task.yield()
        }
    }
}
