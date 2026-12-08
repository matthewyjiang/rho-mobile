import RhoMobileCore
import SwiftUI

/// What the session list's "+" starts, as rho-ui's sidebar's New session
/// and New lead buttons do: the core's `Kind`.
extension Kind {
    /// rho-ui's words (rho-ui-core's `NEW_SESSION`, `NEW_LEAD`).
    var title: String {
        switch self {
        case .session: "New session"
        case .lead: "New lead"
        }
    }

    /// rho-ui's icons, Lucide's SquarePen and Network.
    var symbol: String {
        switch self {
        case .session: "square.and.pencil"
        case .lead: "point.3.connected.trianglepath.dotted"
        }
    }
}

/// The "+" in the session list's toolbar: New session, New lead.
struct StartMenu: View {
    let start: (Kind) -> Void

    var body: some View {
        Menu {
            ForEach([Kind.session, .lead], id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) { start(kind) }
            }
        } label: {
            Label("New", systemImage: "plus")
        }
    }
}

extension View {
    /// Shows the start sheet while `start` holds one, and opens the session
    /// it started once the sheet has gone.
    func startSheet(_ start: Binding<StartView.Start?>) -> some View {
        modifier(StartSheet(start: start))
    }
}

private struct StartSheet: ViewModifier {
    @Binding var start: StartView.Start?
    /// The session the sheet started, while it closes.
    @State private var started: SessionKey?
    @State private var opened: SessionKey?

    func body(content: Content) -> some View {
        content
            .sheet(item: $start, onDismiss: {
                opened = started
                started = nil
            }) { StartView(start: $0) { started = $0 } }
            .navigationDestination(item: $opened) { SessionView(key: $0) }
    }
}

/// A page the start sheet goes on to.
enum StartPage: Hashable {
    /// The projects to start in, or for a lead, to reach.
    case projects
    /// A folder of the machine, its home with nil, and whether it is the
    /// top of a git checkout.
    case folder(String?, git: Bool)
}

/// Starts a session or a lead, as rho-ui's desktop does from its draft:
/// the machine it runs on, the project it works in (a lead's, those it
/// reaches), in the project's checkout or a new worktree, what runs it and
/// on which model, then its first prompt. Once that prompt's turn began,
/// the sheet closes, and the session opens.
struct StartView: View {
    /// What the sheet opens with.
    struct Start: Identifiable {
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
        var starting = false
        var problem: String?
    }

    let kind: Kind
    /// Takes the session started, before the sheet closes.
    let started: (SessionKey) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var machine: String?
    /// What the machine offers, once read.
    @State private var choices: StartChoices?
    /// Why it didn't read.
    @State private var unread: String?
    @State private var project: Project?
    @State private var picked: [Project]
    /// Folders browsed to, offered first among the projects.
    @State private var browsed: [Project] = []
    @State private var checkout: Checkout
    @State private var runtime: Runtime
    @State private var model: ModelPick?
    @State private var prompt: String
    @State private var pages: [StartPage]
    /// Whether the start is on its way, until its first turn began.
    @State private var starting: Bool
    /// Why the last start failed, in rho's words.
    @State private var problem: String?
    @FocusState private var composing: Bool
    /// Whether the last session started in a new worktree: rho-ui offers
    /// the same for the next, across runs too.
    @AppStorage(StartView.worktreeKey) private var inWorktree = false
    private static let worktreeKey = "startsInWorktree"

    init(start: Start, started: @escaping (SessionKey) -> Void) {
        kind = start.kind
        self.started = started
        _machine = State(initialValue: start.machine)
        _project = State(initialValue: start.project)
        _picked = State(initialValue: start.picked)
        let last: Checkout = UserDefaults.standard.bool(forKey: Self.worktreeKey) ? .newWorktree : .local
        _checkout = State(initialValue: start.checkout ?? last)
        _runtime = State(initialValue: start.runtime)
        _model = State(initialValue: start.model)
        _prompt = State(initialValue: start.prompt)
        _pages = State(initialValue: start.pages)
        _starting = State(initialValue: start.starting)
        _problem = State(initialValue: start.problem)
    }

    /// The machines a session may start on: those connected.
    private var machines: [MachineSummary] { store.machines.filter(\.state.isConnected) }

    /// The projects offered: those browsed to, then the machine's.
    private var projects: [Project] {
        let offered = choices?.projects ?? []
        return browsed + offered.filter { project in !browsed.contains { $0.path == project.path } }
    }

    /// The runtime picked, as the machine offers it.
    private var offered: RuntimeChoice? { choices?.runtimes.first { $0.runtime == runtime } }

    var body: some View {
        NavigationStack(path: $pages) {
            Form {
                Section {
                    if machines.count > 1 {
                        Picker("Machine", selection: $machine) {
                            ForEach(machines) { Text($0.label).tag(Optional($0.id)) }
                        }
                    }
                    projectsLink
                    if kind == .session {
                        Picker("Checkout", selection: $checkout) {
                            Label("Local", systemImage: "folder").tag(Checkout.local)
                            Label("New worktree", systemImage: "arrow.triangle.branch").tag(Checkout.newWorktree)
                        }
                        .disabled(project?.git != true)
                    }
                }
                if kind == .session, let choices {
                    runtimeSection(choices)
                }
                if let problem = problem ?? unread {
                    Section { ProblemLabel(problem) }
                }
            }
            .disabled(starting)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .disabled(starting)
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            .navigationDestination(for: StartPage.self) { page($0) }
        }
        .interactiveDismissDisabled(starting)
        .task(id: machine) { await load() }
        .onChange(of: machine) { moved() }
        // A session's runtime picks its models.
        .onChange(of: runtime) { model = nil }
        .onChange(of: project) { if project?.git != true { checkout = .local } }
        .onChange(of: prompt) { problem = nil }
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
        case .session: project?.name ?? "None"
        case .lead: picked.isEmpty ? "None" : picked.map(\.name).joined(separator: ", ")
        }
    }

    @ViewBuilder private func runtimeSection(_ choices: StartChoices) -> some View {
        // One this machine can't run isn't offered, as it would fail.
        let runtimes = choices.runtimes.filter { $0.unavailable == nil }
        Section {
            if runtimes.count > 1 {
                Picker("Runtime", selection: $runtime) {
                    ForEach(runtimes, id: \.runtime) { Text($0.label).tag($0.runtime) }
                }
            }
            Picker("Model", selection: $model) {
                Text(offered?.defaultModel.map { "Default (\($0))" } ?? "Default").tag(ModelPick?.none)
                ForEach(offered?.models ?? [], id: \.self) { Text($0.label).tag(Optional($0)) }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            WrappingField(
                hint: promptHint(kind: kind, runtime: runtime),
                text: $prompt, lines: 1 ... 6, focus: $composing, identifier: "Composer"
            )
            .padding(.leading, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: fieldHeight, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { composing = true }
            if starting {
                ProgressView()
                    .frame(width: touchTarget, height: touchTarget)
                    .accessibilityLabel("Starting")
            } else {
                Button("Send", systemImage: "arrow.up", action: start)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .disabled(!ready)
            }
        }
        .controlSize(.large)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
    }

    /// Whether Send starts it: a prompt, a connected machine whose choices
    /// read, and for a session, its project.
    private var ready: Bool {
        let connected = machine.flatMap { store.machine($0) }?.state.isConnected == true
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && connected && choices != nil && (kind == .lead || project != nil)
    }

    @ViewBuilder private func page(_ page: StartPage) -> some View {
        switch page {
        case .projects:
            ProjectsView(
                kind: kind, projects: projects, home: choices?.home,
                selected: project, picked: $picked
            ) { chosen in
                project = chosen
                pages.removeAll()
            }
        case let .folder(path, git):
            if let machine {
                FolderView(machine: machine, path: path, git: git, home: choices?.home, kind: kind) { chosen in
                    browsed.removeAll { $0.path == chosen.path }
                    browsed.insert(chosen, at: 0)
                    switch kind {
                    case .session:
                        project = chosen
                        pages.removeAll()
                    case .lead:
                        if !picked.contains(where: { $0.path == chosen.path }) { picked.append(chosen) }
                        pages = [.projects]
                    }
                }
            }
        }
    }

    /// Reads what the machine offers; the most recently used project is a
    /// session's, as rho-ui's draft starts in the last one.
    private func load() async {
        guard let machine else { return }
        choices = nil
        unread = nil
        do {
            let read = try await store.startChoices(on: machine)
            choices = read
            if kind == .session, project == nil { project = read.projects.first }
        } catch {
            unread = store.words(of: error)
        }
    }

    /// Another machine: its projects and runtimes, not this one's, as
    /// rho-ui's draft moves to rho's own loop there.
    private func moved() {
        project = nil
        picked = []
        browsed = []
        runtime = .rho
        model = nil
    }

    private func start() {
        guard let machine, ready else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let opening: Store.Opening
        switch kind {
        case .session:
            guard let project else { return }
            opening = .session(NewSession(folder: project.path, checkout: checkout, runtime: runtime, model: model))
        case .lead:
            opening = .lead(projects: picked.map(\.path))
        }
        starting = true
        problem = nil
        composing = false
        Task {
            defer { starting = false }
            do {
                let key = try await store.start(opening, on: machine, prompt: text)
                if kind == .session { inWorktree = checkout == .newWorktree }
                started(key)
                dismiss()
            } catch {
                problem = store.words(of: error)
            }
        }
    }
}

/// The projects a session may start in, or a lead may reach: the recently
/// used first, then the rest, and Browse to go to any folder. A session's
/// is one, a lead's any number.
private struct ProjectsView: View {
    let kind: Kind
    let projects: [Project]
    /// The machine's home, which paths show as `~`; nil where its folders
    /// can't be browsed.
    let home: String?
    let selected: Project?
    @Binding var picked: [Project]
    let choose: (Project) -> Void
    @Environment(Store.self) private var store
    @State private var query = ""

    var body: some View {
        let shown = projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            let recent = shown.filter { $0.used != nil }
            let others = shown.filter { $0.used == nil }
            if !recent.isEmpty {
                Section("Recent") { ForEach(recent, id: \.path, content: row) }
            }
            if !others.isEmpty {
                Section("Projects") { ForEach(others, id: \.path, content: row) }
            }
            if home != nil, query.isEmpty {
                Section {
                    NavigationLink(value: StartPage.folder(nil, git: false)) {
                        Label("Browse", systemImage: "folder")
                    }
                }
            }
        }
        .searchable(text: $query)
        .overlay {
            if shown.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .navigationTitle(kind == .lead ? "Projects" : "Project")
    }

    private func row(_ project: Project) -> some View {
        let checked = switch kind {
        case .session: selected?.path == project.path
        case .lead: picked.contains { $0.path == project.path }
        }
        return Button {
            switch kind {
            case .session: choose(project)
            case .lead:
                if checked { picked.removeAll { $0.path == project.path } } else { picked.append(project) }
            }
        } label: {
            HStack(spacing: 12) {
                ProjectBadge(project: project.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .foregroundStyle(.primary)
                    Text(shortPath(project.path, home: home))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let used = project.used {
                    Text(store.ago(used))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.rhoAccent)
                    .opacity(checked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: touchTarget)
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// One of the machine's folders, browsed through its daemon: its
/// subfolders go on, and Choose (a lead's Add) takes the folder itself.
private struct FolderView: View {
    let machine: String
    /// The folder; nil for the machine's home.
    let path: String?
    /// Whether it is the top of a git checkout.
    let git: Bool
    let home: String?
    let kind: Kind
    let choose: (Project) -> Void
    @Environment(Store.self) private var store
    @State private var folders: Folders?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                ProblemLabel(problem)
            }
            ForEach(folders?.subfolders ?? [], id: \.path) { folder in
                NavigationLink(value: StartPage.folder(folder.path, git: folder.git)) {
                    Label(folder.name, systemImage: folder.git ? "arrow.triangle.branch" : "folder")
                }
            }
        }
        .overlay {
            if folders == nil, problem == nil { ProgressView() }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(kind == .lead ? "Add" : "Choose", systemImage: "checkmark") {
                    guard let folders else { return }
                    let name = (folders.path as NSString).lastPathComponent
                    choose(Project(path: folders.path, name: name, git: git, used: nil))
                }
                .disabled(folders == nil)
            }
        }
        .task {
            do {
                folders = try await store.folders(on: machine, at: path)
            } catch {
                problem = store.words(of: error)
            }
        }
    }

    private var title: String {
        guard let path = folders?.path ?? path else { return "~" }
        return path == home ? "~" : (path as NSString).lastPathComponent
    }
}

/// `path` with the machine's home as `~`, as rho-ui shows a folder.
func shortPath(_ path: String, home: String?) -> String {
    guard let home else { return path }
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
