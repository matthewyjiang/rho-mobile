/// A place in the navigation stack: session list <-> session, with the
/// machines a level off the list.
enum Route: Hashable {
    case session(SessionKey)
    case machines
    case machine(String)
    case devices(machine: String)

    /// The machine the screen is of, or nil for one of every machine's.
    var machine: String? {
        switch self {
        case let .session(key): key.machine
        case .machines: nil
        case let .machine(id), let .devices(id): id
        }
    }
}
