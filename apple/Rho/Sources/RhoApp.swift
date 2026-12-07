import SwiftUI

@main
struct RhoApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            MockupCatalog()
            #else
            // The screens open here once M4 and M5 wire them to the Client.
            Text("rho")
            #endif
        }
    }
}
