/// A place in the app's one navigation stack: session list <-> session,
/// with the machines a level off the list.
enum Route: Hashable {
    case session(machine: String, id: String)
    case machines
    case machine(String)
    case devices(machine: String)
    /// One machine's sessions, where the machines sit above the list.
    case machineSessions(String)
    /// Every machine's sessions that need you, where the machines sit
    /// above the list.
    case needsYou
}
