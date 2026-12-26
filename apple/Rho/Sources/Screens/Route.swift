enum Route: Hashable {
    case session(SessionKey)
    case agents(SessionKey)
    case settings
    case bot
    case machines
    case machine(String)
    case devices(machine: String)

    /// Only a visible transcript acknowledges the session's result.
    var seen: SessionKey? {
        if case let .session(key) = self { key } else { nil }
    }

    /// Agents also needs the session followed when opened from the inbox.
    var session: SessionKey? {
        switch self {
        case let .session(key), let .agents(key): key
        default: nil
        }
    }

    /// The machine the screen is of, or nil for one of every machine's.
    var machine: String? {
        switch self {
        case let .session(key), let .agents(key): key.machine
        case .settings, .bot, .machines: nil
        case let .machine(id), let .devices(id): id
        }
    }
}
