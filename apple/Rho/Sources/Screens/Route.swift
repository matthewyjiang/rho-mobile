/// A place in the navigation stack: session list <-> session, with the
/// machines a level off the list.
enum Route: Hashable {
    case session(SessionKey)
    case machines
    case machine(String)
    case devices(machine: String)
}
