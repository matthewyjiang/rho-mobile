#if DEBUG
import SwiftUI

/// Every mockup, to open one by one (`-mockup all`); or the one named by
/// `-mockup <name>` on the command line, as scripts/shoot-mockups.sh opens
/// them.
struct MockupCatalog: View {
    @State private var open: Mockup? = UserDefaults.standard.string(forKey: "mockup").flatMap { name in
        guard name != "all" else { return nil }
        // A shot of the catalog under a mockup's name would pass for it.
        guard let mockup = Mockup.named(name) else { fatalError("no mockup \(name)") }
        return mockup
    }

    var body: some View {
        if let open {
            MockupHost(mockup: open)
        } else {
            NavigationStack {
                List(Mockup.all) { mockup in
                    Button(mockup.id) { open = mockup }
                }
                .navigationTitle("Mockups")
            }
        }
    }
}
#endif
