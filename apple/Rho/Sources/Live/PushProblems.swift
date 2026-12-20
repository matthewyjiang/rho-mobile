/// Which part of turning push on or off failed. Failures stay separate so
/// a successful network write can't erase an unresolved durable-write or
/// Keychain failure.
enum PushProblemKind {
    case persistence
    case registrationReceipt
    case keychain
    case permission
    case network
}

/// One machine's push failures, merged in the order the machine screen
/// shows them.
struct PushProblemSet: Equatable {
    private var persistence: String?
    private var registrationReceipt: String?
    private var keychain: String?
    private var permission: String?
    private var network: String?

    var text: String? {
        persistence ?? registrationReceipt ?? keychain ?? permission ?? network
    }

    mutating func set(_ kind: PushProblemKind, problem: String?) {
        switch kind {
        case .persistence: persistence = problem
        case .registrationReceipt: registrationReceipt = problem
        case .keychain: keychain = problem
        case .permission: permission = problem
        case .network: network = problem
        }
    }
}
