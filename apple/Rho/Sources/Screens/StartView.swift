import RhoMobileCore
import SwiftUI

extension Kind {
    /// rho-ui's icons for New session and New lead, Lucide's SquarePen and
    /// Network.
    var symbol: String {
        switch self {
        case .session: "square.and.pencil"
        case .lead: "point.3.connected.trianglepath.dotted"
        }
    }
}

/// The "+" in the session list's toolbar, as rho-ui's sidebar's New
/// session and New lead buttons: what it starts.
struct StartMenu: View {
    let start: (Kind) -> Void

    var body: some View {
        Menu {
            ForEach([Kind.session, .lead], id: \.self) { kind in
                Button(startTitle(kind: kind), systemImage: kind.symbol) { start(kind) }
            }
        } label: {
            Label("New", systemImage: "plus")
        }
    }
}

extension View {
    /// Shows the start sheet while `start` holds one, and once the sheet
    /// has gone, `open`s the session it started.
    func startSheet(_ start: Binding<StartView.Setup?>, open: @escaping (SessionKey) -> Void) -> some View {
        modifier(StartSheet(start: start, open: open))
    }
}

private struct StartSheet: ViewModifier {
    @Binding var start: StartView.Setup?
    let open: (SessionKey) -> Void
    /// The session the sheet started, while it closes.
    @State private var started: SessionKey?

    func body(content: Content) -> some View {
        content
            .sheet(item: $start, onDismiss: {
                if let started { open(started) }
                started = nil
            }) { StartView(setup: $0) { started = $0 } }
    }
}

/// Which read of a machine's choices the sheet waits for.
private struct Reading: Hashable {
    let machine: String?
    let `try`: Int
}

/// Starts a session or a lead, as rho-ui's desktop does from its draft:
/// the machine it runs on, the project it works in (a lead's, those it
/// reaches), in the project's checkout or a new worktree, what runs it and
/// on which model, then its first prompt. Once that prompt's turn began,
/// the sheet closes, and the session opens.
struct StartView: View {
    /// How the start is set up.
    struct Setup: Identifiable {
        let id = UUID()
        var kind: Kind
        /// The machine it runs on.
        var machine: String?
        /// A session's project; nil for the most recently used.
        var project: Project?
        /// A lead's projects, in the order picked.
        var picked: [Project] = []
        /// Nil for the last one chosen, as rho-ui keeps it.
        var checkout: Checkout?
        var runtime: Runtime = .rho
        var model: ModelPick?
        var prompt = ""
        var pages: [StartPage] = []
        /// Whether the start is on its way, until its first turn began.
        var starting = false
        /// Why the last start failed, in rho's words.
        var problem: String?
        /// Whether the sheet opens with the keyboard up on the prompt: the
        /// mockups'.
        var focusPrompt = false
    }

    /// Takes the session started, before the sheet closes.
    let started: (SessionKey) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var setup: Setup
    /// What the machine offers, once read.
    @State private var choices: StartChoices?
    /// Why it didn't read.
    @State private var unread: String?
    /// Folders browsed to, offered first among the projects.
    @State private var browsed: [Project] = []
    /// Counts the tries at reading the machine's choices.
    @State private var reads = 0
    /// The start on its way.
    @State private var startTask: Task<Void, Never>?
    /// The first prompt's attachments, until sent or removed.
    @State private var attachments = ComposerAttachments()
    @FocusState private var composing: Bool
    @ScaledLayout private var layout
    private let focusPrompt: Bool
    /// Whether the last session started in a new worktree: rho-ui offers
    /// the same for the next, across runs too.
    @AppStorage(StartView.worktreeKey) private var inWorktree = false
    private static let worktreeKey = "startsInWorktree"

    init(setup: Setup, started: @escaping (SessionKey) -> Void) {
        var setup = setup
        if setup.checkout == nil {
            setup.checkout = UserDefaults.standard.bool(forKey: Self.worktreeKey) ? .newWorktree : .local
        }
        _setup = State(initialValue: setup)
        focusPrompt = setup.focusPrompt
        self.started = started
    }

    private var kind: Kind { setup.kind }

    /// The machines a session may start on: those connected.
    private var machines: [MachineSummary] { store.machines.filter(\.state.isConnected) }

    /// The projects offered: those browsed to, then the machine's.
    private var projects: [Project] {
        let offered = choices?.projects ?? []
        return browsed + offered.filter { project in !browsed.contains { $0.path == project.path } }
    }

    /// The runtime picked, as the machine offers it.
    private var offered: RuntimeChoice? { choices?.runtimes.first { $0.runtime == setup.runtime } }

    /// Why this can't start on the machine, before anything is sent: a rho
    /// from before 3.11 makes no lead's folder.
    private var refused: String? {
        guard kind == .lead, let choices, choices.home == nil else { return nil }
        return "Rho there is too old to start a lead. Update it."
    }

    var body: some View {
        NavigationStack(path: $setup.pages) {
            Form {
                Section {
                    if machines.count > 1 {
                        Picker("Machine", selection: $setup.machine) {
                            ForEach(machines) { Text($0.label).tag(Optional($0.id)) }
                        }
                    }
                    projectsLink
                    if kind == .session {
                        Picker("Checkout", selection: $setup.checkout) {
                            Label("Local", systemImage: "folder").tag(Checkout?.some(.local))
                            Label("New worktree", systemImage: "arrow.triangle.branch").tag(Checkout?.some(.newWorktree))
                        }
                        .disabled(setup.project?.git != true)
                    }
                }
                if kind == .session, let choices {
                    runtimeSection(choices)
                }
                if let problem = setup.problem ?? refused {
                    Section { ProblemLabel(problem) }
                } else if let unread {
                    Section {
                        ProblemLabel(unread)
                        Button("Try again") { reads += 1 }
                    }
                }
            }
            .disabled(setup.starting)
            .navigationTitle(startTitle(kind: kind))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Gives up a start on its way too: one waiting for its
                    // machine to come back may wait long.
                    Button("Cancel", systemImage: "xmark") {
                        startTask?.cancel()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer
                    .padding([.horizontal, .bottom])
                    .padding(.top, layout[Space.paneInset])
            }
            .navigationDestination(for: StartPage.self) { page($0) }
        }
        .interactiveDismissDisabled(setup.starting)
        .onAppear {
            // Focus can't start set; this is the mockups' keyboard.
            if focusPrompt { composing = true }
        }
        .task(id: Reading(machine: setup.machine, try: reads)) { await load() }
        .onChange(of: setup.machine) { moved() }
        // A session's runtime picks its models.
        .onChange(of: setup.runtime) { setup.model = nil }
        // Only a git project has worktrees; a session in one starts as the
        // last did.
        .onChange(of: setup.project) { was, project in
            if project?.git != true {
                setup.checkout = .local
            } else if was?.git != true {
                setup.checkout = inWorktree ? .newWorktree : .local
            }
        }
        .onChange(of: setup.prompt) { setup.problem = nil }
    }

    private var projectsLink: some View {
        NavigationLink(value: StartPage.projects) {
            LabeledContent(kind == .lead ? "Projects" : "Project") {
                if choices == nil, unread == nil {
                    ProgressView()
                } else {
                    Text(projectsLine)
                        .lineLimit(1)
                }
            }
        }
        .disabled(choices == nil)
    }

    /// What the projects row says: a session's project, a lead's picks.
    private var projectsLine: String {
        switch kind {
        case .session: setup.project?.name ?? "None"
        case .lead: setup.picked.isEmpty ? "None" : setup.picked.map(\.name).joined(separator: ", ")
        }
    }

    @ViewBuilder private func runtimeSection(_ choices: StartChoices) -> some View {
        // One this machine can't run isn't offered, as it would fail.
        let runtimes = choices.runtimes.filter { $0.unavailable == nil }
        Section {
            if runtimes.count > 1 {
                Picker("Runtime", selection: $setup.runtime) {
                    ForEach(runtimes, id: \.runtime) { Text($0.label).tag($0.runtime) }
                }
            }
            Picker("Model", selection: $setup.model) {
                Text(offered?.defaultModel.map { "Default (\($0))" } ?? "Default").tag(ModelPick?.none)
                ForEach(offered?.models ?? [], id: \.self) { Text($0.label).tag(Optional($0)) }
            }
        }
    }

    private var composer: some View {
        Composer(
            hint: promptHint(kind: kind, runtime: setup.runtime),
            text: $setup.prompt,
            focus: $composing,
            attachments: attachments,
            send: .init(title: "Send", enabled: ready, run: start),
            busy: setup.starting ? "Starting" : nil
        )
    }

    /// Whether Send starts it: a prompt or attachments, a connected
    /// machine whose choices read and that can start it, and for a
    /// session, its project.
    private var ready: Bool {
        let connected = setup.machine.flatMap { store.machine($0) }?.state.isConnected == true
        let text = setup.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = !text.isEmpty || !attachments.items.isEmpty
        return content && attachments.loading == 0 && connected && choices != nil && refused == nil
            && (kind == .lead || setup.project != nil)
    }

    @ViewBuilder private func page(_ page: StartPage) -> some View {
        switch page {
        case .projects:
            ProjectsView(
                kind: kind, projects: projects, home: choices?.home,
                selected: setup.project, picked: $setup.picked
            ) { chosen in
                setup.project = chosen
                setup.pages.removeAll()
            }
        case let .folder(path):
            if let machine = setup.machine {
                FolderView(machine: machine, path: path, home: choices?.home, kind: kind, choose: take)
            }
        }
    }

    /// Takes `project`, browsed to: a session's project, or one more of a
    /// lead's.
    private func take(_ project: Project) {
        browsed.removeAll { $0.path == project.path }
        browsed.insert(project, at: 0)
        switch kind {
        case .session:
            setup.project = project
            setup.pages.removeAll()
        case .lead:
            if !setup.picked.contains(where: { $0.path == project.path }) { setup.picked.append(project) }
            setup.pages = [.projects]
        }
    }

    /// Reads what the machine offers; the most recently used project is a
    /// session's, as rho-ui's draft starts in the last one.
    private func load() async {
        guard let machine = setup.machine else { return }
        choices = nil
        unread = nil
        // Another machine's, or another try's, may come after: it goes.
        let current = { !Task.isCancelled && machine == setup.machine }
        do {
            let read = try await store.startChoices(on: machine)
            guard current() else { return }
            choices = read
            if kind == .session, setup.project == nil { setup.project = read.projects.first }
        } catch {
            guard current() else { return }
            unread = store.words(of: error)
        }
    }

    /// Another machine: its projects and runtimes, not this one's, as
    /// rho-ui's draft moves to rho's own loop there.
    private func moved() {
        setup.project = nil
        setup.picked = []
        browsed = []
        setup.runtime = .rho
        setup.model = nil
    }

    private func start() {
        guard let machine = setup.machine, ready else { return }
        let text = setup.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let opening: Store.Opening
        switch kind {
        case .session:
            guard let project = setup.project else { return }
            let checkout = setup.checkout ?? .local
            opening = .session(NewSession(folder: project.path, checkout: checkout, runtime: setup.runtime, model: setup.model))
        case .lead:
            opening = .lead(projects: setup.picked.map(\.path))
        }
        setup.starting = true
        setup.problem = nil
        composing = false
        startTask = Task {
            defer { setup.starting = false }
            do {
                let key = try await store.start(opening, on: machine, prompt: text, attachments: attachments.outgoing)
                // Cancelled once its turn began: it runs, from the list.
                guard !Task.isCancelled else { return store.unfollowStarted(key) }
                if kind == .session { inWorktree = setup.checkout == .newWorktree }
                started(key)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                setup.problem = store.words(of: error)
            }
        }
    }
}
