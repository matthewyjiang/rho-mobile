import SwiftUI

@main
struct RhoApp: App {
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var delegate
    /// The app's one store, which owns its one client; none while the
    /// mockups show instead.
    @State private var store: Store? = Self.openStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            if let store {
                AppRoot().environment(store)
            } else {
                #if DEBUG
                MockupCatalog()
                #endif
            }
        }
        // To the background, the store closes the connections; back, it
        // dials them again (plan §1.7).
        .onChange(of: scenePhase) { _, phase in store?.sceneMoved(to: phase) }
    }

    /// The store this launch runs on: the app as the user has it, unless a
    /// Debug build's launch options say otherwise. `-mockup <name>` shows a
    /// mockup instead (scripts/shoot-mockups.sh), `-mockup all` the
    /// catalog; `-forget-machines YES` starts with nothing paired, as each
    /// UI test does.
    private static func openStore() -> Store? {
        #if DEBUG
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "mockup") == nil else { return nil }
        if defaults.bool(forKey: "forget-machines") { MachineBook.forgetAll() }
        #endif
        return Store.live()
    }
}
