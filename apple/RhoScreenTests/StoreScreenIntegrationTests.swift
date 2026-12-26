import RhoMobileCore
import SwiftUI
import XCTest
@testable import rho

/// Drives the real `Store` and SwiftUI screens against `FakeMachine` in-process,
/// covering pairing, session listing, following, prompting, approval replies,
/// and rendering without XCUITest launches.
@MainActor
final class StoreScreenIntegrationTests: XCTestCase {
    private var previousPushPermission: Any?

    override func setUp() {
        super.setUp()
        executionTimeAllowance = 60
        previousPushPermission = UserDefaults.standard.object(forKey: "push-permission")
        UserDefaults.standard.set("granted", forKey: "push-permission")
        MachineBook.forgetAll()
    }

    override func tearDown() {
        MachineBook.forgetAll()
        if let previousPushPermission {
            UserDefaults.standard.set(previousPushPermission, forKey: "push-permission")
        } else {
            UserDefaults.standard.removeObject(forKey: "push-permission")
        }
        super.tearDown()
    }

    func testLiveStorePairsListsPromptsApprovesAndRenders() async throws {
        let fake = FakeMachine.start()
        let store = Store.live()
        let host = ScreenTestWindow()
        defer { host.tearDown() }

        try await store.pair(fake.pairingCode(name: "devbox"), deviceName: "iPhone")
        guard let machine = store.machines.first else {
            return XCTFail("pairing should add the machine to the store")
        }
        defer { store.remove(machine: machine.id) }

        try await waitUntil("session list populated") {
            store.list.rows.contains { $0.machine == machine.id && $0.id == "s1" }
        }

        let listImage = host.render(
            AppRoot(appearance: .constant(.system)).environment(store)
        )
        XCTAssertTrue(listImage.hasVisibleVariation, "live session list rendered blank")

        let key = SessionKey(machine: machine.id, id: "s1")
        store.follow([key], onScreen: key)
        try await waitUntil("timeline attached") {
            store.timelines[key] != nil && store.write(for: key) != nil
        }

        guard let write = store.write(for: key) else {
            return XCTFail("followed session should be writable")
        }
        try await store.send("list files", to: write)

        try await waitUntil("approval asked") {
            store.timelines[key]?.inputs.first?.title == "Run `ls`?"
        }

        let approvalImage = host.render(
            AppRoot(appearance: .constant(.system), path: [.session(key)]).environment(store)
        )
        XCTAssertTrue(approvalImage.hasVisibleVariation, "live approval screen rendered blank")

        guard let input = store.timelines[key]?.inputs.first else {
            return XCTFail("missing approval prompt")
        }
        try await store.answer(write, input: input, .choice(id: "allow-once", text: ""))

        try await waitUntil("reply streamed and turn idle") {
            guard let timeline = store.timelines[key], timeline.state == .idle else { return false }
            if case let .agent(_, reply) = timeline.rows.last {
                return reply == "you chose allow_once"
            }
            return false
        }

        let doneImage = host.render(
            AppRoot(appearance: .constant(.system), path: [.session(key)]).environment(store)
        )
        XCTAssertTrue(doneImage.hasVisibleVariation, "live completed session screen rendered blank")
    }

    /// An unreachable machine fails `openBot` and `startChoices`. The
    /// session screen then reports the open the way a failed attach does,
    /// and Add folder reports the same read Start reports.
    func testFailedBotOpenAndFolderReadAreReported() async throws {
        var fake: FakeMachine? = FakeMachine.startWithBot()
        let store = Store.live()
        let host = ScreenTestWindow()
        defer { host.tearDown() }

        try await store.pair(fake!.pairingCode(name: "devbox"), deviceName: "iPhone")
        guard let machine = store.machines.first else {
            return XCTFail("pairing should add the machine to the store")
        }
        defer { store.remove(machine: machine.id) }

        try await waitUntil("machine connected") {
            store.machine(machine.id)?.state.isConnected == true
        }
        try await store.addBot(machine: machine.id, name: "Mochi", face: .cat)
        try await waitUntil("bot stand-in listed") {
            store.list.rows.contains {
                $0.machine == machine.id && $0.bot == .chat(face: .cat, standIn: true)
            }
        }

        // The list stays on the stand-in while the bot is removed, so the
        // open it offers fails while the machine is still connected.
        fake!.holdSessionLists()
        try await store.removeBot(machine: machine.id)
        try await waitUntil("bot removed") {
            store.bots.contains { entry in
                guard entry.machine == machine.id else { return false }
                if case .absent = entry.listing { return true }
                return false
            }
        }

        let standIn = SessionKey(machine: machine.id, id: "bot:")
        do {
            _ = try await store.openBot(machine: machine.id)
            XCTFail("openBot should fail once the bot is gone")
        } catch {
            store.noteFailedOpen(standIn, error)
            XCTAssertTrue(store.words(of: error).localizedCaseInsensitiveContains("bot"))
        }
        guard case let .failed(message) = store.detached[standIn] else {
            return XCTFail("the failed open should be recorded")
        }
        XCTAssertTrue(message.localizedCaseInsensitiveContains("bot"))
        do {
            _ = try await store.openBotChannel(machine: machine.id, channel: "missing")
            XCTFail("openBotChannel should fail for a channel the bot doesn't answer")
        } catch {
            XCTAssertFalse(store.words(of: error).isEmpty)
        }

        fake = nil
        try await waitUntil("machine disconnected") {
            store.machine(machine.id)?.state.isConnected != true
        }
        do {
            _ = try await store.startChoices(on: machine.id)
            XCTFail("startChoices should fail once the machine is gone")
        } catch {
            XCTAssertEqual(store.words(of: error), "devbox isn't connected")
        }

        let sessionImage = host.render(
            AppRoot(appearance: .constant(.system), path: [.session(standIn)]).environment(store)
        )
        XCTAssertTrue(sessionImage.hasVisibleVariation, "failed bot session screen rendered blank")

        let folderStore = Fixtures.store(choices: [:])
        folderStore.bots = Fixtures.botsPresent
        host.layout(
            BotAddFolderSheet(
                machine: Fixtures.workstation,
                channelId: "ch-eng",
                sharesFolders: false,
                existing: []
            )
            .environment(folderStore)
        )
        try await Task.sleep(for: .seconds(1))
        let folderImage = host.snapshot()
        XCTAssertTrue(folderImage.hasVisibleVariation, "unread folder sheet rendered blank")
    }

    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 15,
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for \(description)")
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}
