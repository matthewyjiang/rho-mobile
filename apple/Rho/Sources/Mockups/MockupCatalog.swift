#if DEBUG
import SwiftUI

/// Every mockup, to open one by one; or the one named by `-mockup <name>`
/// on the command line, as scripts/shoot-mockups.sh opens them.
struct MockupCatalog: View {
    @State private var open: Mockup? = UserDefaults.standard.string(forKey: "mockup").flatMap(Mockup.named)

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
