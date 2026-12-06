import SwiftUI

@main
struct RhoApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            MockupCatalog()
            #else
            // The screens are wired in M4 and M5, once their mockups are
            // approved.
            Text("rho")
            #endif
        }
    }
}
