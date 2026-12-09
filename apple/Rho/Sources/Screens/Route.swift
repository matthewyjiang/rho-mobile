/// A place in the navigation stack: session list <-> session, a session's
/// agents a level off it, and the machines a level off the list.
enum Route: Hashable {
    case session(SessionKey)
    case agents(SessionKey)
    case machines
    case machine(String)
    case devices(machine: String)

    /// The session a session screen shows; nil for any other screen.
    var session: SessionKey? {
        if case let .session(key) = self { key } else { nil }
    }

    /// The session the person sees on this screen: a session's, or its
    /// agents', as the desktop's Agents tab keeps its session on screen.
    var seen: SessionKey? {
        switch self {
        case let .session(key), let .agents(key): key
        default: nil
        }
    }

    /// The machine the screen is of, or nil for one of every machine's.
    var machine: String? {
        switch self {
        case let .session(key), let .agents(key): key.machine
        case .machines: nil
        case let .machine(id), let .devices(id): id
        }
    }
}
