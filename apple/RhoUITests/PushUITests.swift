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

    /// A machine whose daemon names push shows Notifications. Turning it on
    /// registers this device in the Debug build's sandbox environment;
    /// turning it off unregisters.
    func testNotificationsToggleRegistersAndUnregisters() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairing(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        let toggle = app.switches["Notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: wait), "push is offered: \(app.debugDescription)")

        let reader = Client()
        try reader.connect(machine: fake.machine(id: "reader"))
        tap(toggle)
        eventually("the toggle is on") { toggle.value as? String == "1" }
        await eventuallyAsync("the device registers") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environment == .sandbox
        }

        tap(toggle)
        eventually("the toggle is off") { toggle.value as? String == "0" }
        await eventuallyAsync("the device unregisters") {
            let registration = await pushRegistration(reader)
            return registration.read && registration.environment == nil
        }
    }

    /// A daemon that doesn't name push, though it still serves devices,
    /// offers no Notifications row.
    func testNotificationsToggleIsAbsentWherePushIsNotSetUp() {
        let fake = FakeMachine.startWithoutPush()
        defer { withExtendedLifetime(fake) {} }
        let app = launchWithPush()
        pair(app, fake.pairing(name: "devbox"))
        openMachine(app, "devbox")
        expectConnected(app)
        XCTAssertFalse(app.switches["Notifications"].waitForExistence(timeout: 2), "push is not offered")
    }

    /// The ordinary app with a push token injected, paired afresh.
    private func launchWithPush() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-forget-machines", "YES",
            "-push-token", token,
            "-push-permission", "granted",
        ]
        app.launch()
        return app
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

    /// The device's registration as a second client on the same bridge
    /// token lists it. `read` is false while a connection or read is still
    /// starting, so an unread registration doesn't pass as an unregister.
    private func pushRegistration(_ client: Client) async -> (read: Bool, environment: PushEnvironment?) {
        guard let devices = try? await client.devices(machine: "reader") else { return (false, nil) }
        return (true, devices.devices.first { $0.thisDevice }?.push)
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
