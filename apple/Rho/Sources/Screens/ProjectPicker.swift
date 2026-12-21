import RhoMobileCore
import SwiftUI

/// A page the start sheet goes on to.
enum StartPage: Hashable {
    /// The projects to start in, or for a lead, to reach.
    case projects
    /// A folder of the machine, its home with nil.
    case folder(String?)
}

/// The projects a session may start in, or a lead may reach, as rho-ui's
/// project picker lists them: the recently used first, then the rest, and
/// Browse to go to any folder. A session's is one, a lead's any number.
struct ProjectsView: View {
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
    @ScaledLayout private var layout

    var body: some View {
        let shown = projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            if home != nil, query.isEmpty {
                Section {
                    NavigationLink(value: StartPage.folder(nil)) {
                        Label("Browse", systemImage: "folder")
                    }
                }
            }
            let recent = shown.filter { $0.used != nil }
            let others = shown.filter { $0.used == nil }
            if !recent.isEmpty {
                Section("Recent") { ForEach(recent, id: \.path, content: row) }
            }
            if !others.isEmpty {
                Section("Projects") { ForEach(others, id: \.path, content: row) }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .navigationBarTitleDisplayMode(.inline)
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
            HStack(spacing: layout[Space.group]) {
                ProjectStack(projects: [project.name])
                VStack(alignment: .leading, spacing: layout[Row.detail]) {
                    Text(project.name)
                        .foregroundStyle(.primary)
                    Text(shortPath(project.path, home: home))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: layout[Space.sibling])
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
            .frame(minHeight: Control.hitArea.points)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// One of the machine's folders, browsed through its daemon: its
/// subfolders go on, and Choose (a lead's Add) takes the project the
/// folder is in, as rho-ui adds a folder.
struct FolderView: View {
    let machine: String
    /// The folder; nil for the machine's home.
    let path: String?
    let home: String?
    let kind: Kind
    let choose: (Project) -> Void
    @Environment(Store.self) private var store
    @State private var destination: String?
    @State private var folders: Folders?
    @State private var problem: String?

    private var currentPath: String? { folders?.path ?? destination ?? path ?? home }

    var body: some View {
        List {
            if let problem {
                ProblemLabel(problem)
            }
            if folders != nil || problem != nil, let at = currentPath, at != "/" {
                let parent = (at as NSString).deletingLastPathComponent
                Button { open(parent) } label: {
                    Label(shortPath(parent, home: home), systemImage: "arrow.turn.left.up")
                }
            }
            ForEach(folders?.subfolders ?? [], id: \.path) { folder in
                Button { open(folder.path) } label: {
                    Label(folder.name, systemImage: folder.git ? "arrow.triangle.branch" : "folder")
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .id(destination)
        .overlay {
            if folders == nil, problem == nil { ProgressView() }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(kind == .lead ? "Add" : "Choose") {
                    if let folders { choose(folders.project) }
                }
                .disabled(folders == nil)
            }
        }
        .task(id: destination) {
            do {
                let read = try await store.folders(on: machine, at: destination ?? path)
                guard !Task.isCancelled else { return }
                folders = read
            } catch {
                guard !Task.isCancelled else { return }
                problem = store.words(of: error)
            }
        }
    }

    private func open(_ path: String) {
        guard path != destination else { return }
        folders = nil
        problem = nil
        destination = path
    }

    private var title: String {
        guard let path = currentPath else { return "~" }
        return path == home ? "~" : (path as NSString).lastPathComponent
    }
}

/// `path` with the machine's home as `~`, as rho-ui shows a folder.
func shortPath(_ path: String, home: String?) -> String {
    guard let home else { return path }
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
