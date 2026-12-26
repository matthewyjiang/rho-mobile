import RhoMobileCore
import SwiftUI

// MARK: - Add Bot Sheet (with Face Picker)

struct BotAddSheet: View {
    struct Start: Identifiable {
        let id = UUID()
        var machine: String
        var name = ""
        var face: BotFace = .chat
    }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledLayout private var layout

    @State private var machine: String
    @State private var name: String
    @State private var face: BotFace
    @State private var asking = false
    @State private var problem: String?

    init(start: Start) {
        _machine = State(initialValue: start.machine)
        _name = State(initialValue: start.name)
        _face = State(initialValue: start.face)
    }

    private var eligibleMachines: [MachineBotEntry] {
        store.bots.filter {
            if case let .absent(removalWaits) = $0.listing { return removalWaits == nil }
            return false
        }
    }

    private var columns: [GridItem] {
        let count = textSize.isAccessibilitySize ? 2 : 3
        return Array(repeating: GridItem(.flexible(), spacing: layout[Space.sibling]), count: count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .disabled(asking)
                        .accessibilityIdentifier("bot-name-field")
                }

                Section("Face") {
                    LazyVGrid(columns: columns, spacing: layout[Space.sibling]) {
                        ForEach(BotFace.all, id: \.self) { candidate in
                            let selected = candidate == face
                            Button {
                                face = candidate
                            } label: {
                                VStack(spacing: layout[Space.part]) {
                                    BotFaceIcon(face: candidate, size: BotFaceSize.picker)
                                    Text(candidate.displayName)
                                        .font(.caption)
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: layout[BotFaceSize.pickerCell])
                                .padding(layout[Space.part])
                                .background(
                                    RoundedRectangle(cornerRadius: Radius.card.points)
                                        .fill(selected ? Color.rhoAccent.opacity(0.14) : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Radius.card.points)
                                        .stroke(selected ? Color.rhoAccent : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1) // layout: selected vs unselected picker cell border
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(asking)
                            .accessibilityLabel(candidate.displayName)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, layout[Space.part])
                }

                if eligibleMachines.count > 1 {
                    Section("Machine") {
                        Picker("Machine", selection: $machine) {
                            ForEach(eligibleMachines, id: \.machine) { entry in
                                Text(verbatim: store.machine(entry.machine)?.label ?? entry.machine)
                                    .tag(entry.machine)
                            }
                        }
                        .disabled(asking)
                    }
                }

                if let problem {
                    Section {
                        ProblemLabel(problem)
                    }
                }
            }
            .navigationTitle("Add bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(asking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { submit() }
                        .disabled(asking || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !asking else { return }
        asking = true
        problem = nil
        Task {
            do {
                try await store.addBot(machine: machine, name: trimmed, face: face)
                dismiss()
            } catch {
                problem = error.localizedDescription
                asking = false
            }
        }
    }
}

// MARK: - Rename Bot Sheet

struct BotRenameSheet: View {
    let machine: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var asking = false
    @State private var problem: String?

    init(machine: String, currentName: String) {
        self.machine = machine
        _name = State(initialValue: currentName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .disabled(asking)
                }
                if let problem {
                    Section {
                        ProblemLabel(problem)
                    }
                }
            }
            .navigationTitle("Rename bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(asking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rename") { submit() }
                        .disabled(asking || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !asking else { return }
        asking = true
        problem = nil
        Task {
            do {
                try await store.renameBot(machine: machine, name: trimmed)
                dismiss()
            } catch {
                problem = error.localizedDescription
                asking = false
            }
        }
    }
}

// MARK: - Discord Token Sheet

struct BotDiscordSheet: View {
    struct Target: Identifiable {
        let id = UUID()
        let machine: String
        let botName: String
        let replaces: Bool
    }

    let target: Target
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var token = ""
    @State private var checking = false
    @State private var problem: String?

    private static let portalURL = URL(string: "https://discord.com/developers/applications")!

    var body: some View {
        NavigationStack {
            Form {
                Section("Discord bot token") {
                    SecureField("Token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(checking)
                    Link("Create one on Discord", destination: Self.portalURL)
                }
                if let problem {
                    Section {
                        ProblemLabel(problem)
                    }
                }
            }
            .navigationTitle(target.replaces ? "Replace token" : "Add to Discord")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(checking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { submit() }
                        .disabled(checking || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func submit() {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !checking else { return }
        token = ""
        checking = true
        problem = nil
        Task {
            do {
                try await store.addBotToDiscord(machine: target.machine, token: trimmed)
                dismiss()
            } catch {
                problem = error.localizedDescription
                checking = false
            }
        }
    }
}

// MARK: - Delete Confirmation Sheet

struct BotDeleteSheet: View {
    struct Target: Identifiable {
        let id = UUID()
        let machine: String
        let part: BotPartKind
        let name: String
        let removal: BotRemovalSummary
    }

    let target: Target
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var deleting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Deleted") {
                    ForEach(deletedLines, id: \.text) { item in
                        Label(item.text, systemImage: item.symbol)
                    }
                }
                Section("Kept") {
                    Text(keptLine)
                        .foregroundStyle(.secondary)
                }
                if let problem {
                    Section {
                        ProblemLabel(problem)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(deleting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(verb, role: .destructive) { confirm() }
                        .disabled(deleting)
                }
            }
        }
    }

    private var verb: String {
        switch target.part {
        case .whole: "Delete"
        case .channel: "Remove"
        }
    }

    private var title: String {
        "\(verb) \(target.name)?"
    }

    private var keptLine: String {
        switch target.part {
        case .whole: "Sessions it started, and everything on Discord"
        case .channel: "The bot's private chat and memory, sessions it started, and everything on Discord"
        }
    }

    private var deletedLines: [(symbol: String, text: String)] {
        let r = target.removal
        var lines: [(String, String)] = []
        let talks = r.channelConversations
        let talksText = talks > 0 ? "\(talks) \(talks == 1 ? "channel conversation" : "channel conversations")" : nil
        if r.chat, let talksText {
            lines.append(("bubble.left", "Its chat and \(talksText)"))
        } else if r.chat {
            lines.append(("bubble.left", "Its chat"))
        } else if let talksText {
            lines.append(("bubble.left", talksText))
        }
        if case .channel = target.part {
            lines.append(("person", "Who has access"))
        }
        if r.memory {
            lines.append(("brain", "Its memory"))
        }
        if r.token {
            lines.append(("key", "Its Discord token"))
        }
        if r.fileCount > 0 {
            let named = r.files.prefix(3).joined(separator: ", ")
            let more = UInt64(r.files.prefix(3).count) < r.fileCount ? ", …" : ""
            let word = r.fileCount == 1 ? "file" : "files"
            lines.append(("folder", "\(r.fileCount) \(word) in its folder: \(named)\(more)"))
        }
        return lines
    }

    private func confirm() {
        guard !deleting else { return }
        deleting = true
        problem = nil
        Task {
            do {
                switch target.part {
                case .whole:
                    try await store.removeBot(machine: target.machine)
                case let .channel(id):
                    try await store.changeBotChannel(machine: target.machine, channel: id, edit: .remove)
                }
                dismiss()
            } catch {
                problem = error.localizedDescription
                deleting = false
            }
        }
    }
}

// MARK: - Add Channel Sheet

struct BotAddChannelSheet: View {
    let machine: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    @State private var channels: [BotVisibleChannelSummary]?
    @State private var problem: String?
    @State private var addingId: String?

    private var existingIds: Set<String> {
        guard let entry = store.bots.first(where: { $0.machine == machine }),
              case let .present(bot) = entry.listing,
              let discord = bot.discord
        else { return [] }
        return Set(discord.channels.map(\.id))
    }

    var body: some View {
        NavigationStack {
            List {
                if let problem {
                    ProblemLabel(problem)
                } else if let channels {
                    let available = channels.filter { !existingIds.contains($0.id) }
                    if available.isEmpty {
                        Text("No channels to add")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(available, id: \.id) { channel in
                            Button {
                                add(channel.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: layout[Row.detail]) {
                                        Text(verbatim: "#\(channel.name)")
                                            .font(.body.weight(.medium))
                                            .lineLimit(1)
                                        Text(verbatim: channel.serverName)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if addingId == channel.id {
                                        ProgressView()
                                    }
                                }
                                .frame(minHeight: Control.hitArea.points)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .disabled(addingId != nil)
                        }
                    }
                } else {
                    HStack(spacing: layout[Space.sibling]) {
                        ProgressView()
                        Text("Loading…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Add channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                do {
                    channels = try await store.botChannels(machine: machine)
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func add(_ id: String) {
        addingId = id
        Task {
            do {
                try await store.changeBotChannel(machine: machine, channel: id, edit: .add)
                dismiss()
            } catch {
                problem = error.localizedDescription
                addingId = nil
            }
        }
    }
}

// MARK: - Channel Detail View (Accounts, Levels, Readable Folders)

struct BotChannelDetailView: View {
    let machine: String
    let channelId: String
    let sharesFolders: Bool
    var open: (Route) -> Void = { _ in }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    @State private var addingAccount = false
    @State private var addingFolder = false
    @State private var deleteTarget: BotDeleteSheet.Target?
    @State private var problem: String?

    private var channel: BotChannelSummary? {
        guard let entry = store.bots.first(where: { $0.machine == machine }),
              case let .present(bot) = entry.listing,
              let discord = bot.discord
        else { return nil }
        return discord.channels.first(where: { $0.id == channelId })
    }

    var body: some View {
        List {
            if let channel {
                Section {
                    Button {
                        openSession()
                    } label: {
                        Label("Open session", systemImage: "bubble.left")
                            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                            .contentShape(.rect)
                    }
                } footer: {
                    Text(verbatim: channel.serverName)
                }

                Section("Access") {
                    ForEach(channel.accounts, id: \.id) { account in
                        accountRow(account, in: channel)
                    }
                    Button {
                        addingAccount = true
                    } label: {
                        Label("Add…", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                            .contentShape(.rect)
                    }
                }

                Section("Folders") {
                    ForEach(channel.folders, id: \.folderKey) { folder in
                        folderRow(folder)
                    }
                    Button {
                        addingFolder = true
                    } label: {
                        Label("Add…", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                            .contentShape(.rect)
                    }
                }

                Section {
                    Button("Remove channel…", role: .destructive) {
                        confirmRemove(name: "#\(channel.name)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(channel.map { "#\($0.name)" } ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addingAccount) {
            BotAddAccountSheet(machine: machine, channelId: channelId)
        }
        .sheet(isPresented: $addingFolder) {
            BotAddFolderSheet(
                machine: machine,
                channelId: channelId,
                sharesFolders: sharesFolders,
                existing: channel?.folders ?? []
            )
        }
        .sheet(item: $deleteTarget) { target in
            BotDeleteSheet(target: target)
        }
        .onChange(of: channel == nil) { _, gone in
            if gone { dismiss() }
        }
        .alert(
            "Couldn't update channel",
            isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }),
            presenting: problem
        ) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private func accountRow(_ account: BotAccountSummary, in channel: BotChannelSummary) -> some View {
        let duplicateName = channel.accounts.count { $0.name == account.name } > 1
        return HStack(spacing: layout[Space.sibling]) {
            Image(systemName: account.bot ? "cpu" : "person")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                HStack(spacing: layout[Space.part]) {
                    Text(verbatim: account.name)
                        .lineLimit(1)
                    if account.owner {
                        Text("You")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if account.bot {
                        Text("Bot")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if duplicateName {
                    Text(verbatim: account.id)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: layout[Space.sibling])
            if account.owner {
                Text(account.level.label)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Level", selection: Binding(
                    get: { account.level },
                    set: { setLevel(account: account.id, level: $0) }
                )) {
                    Text(BotLevel.none.label).tag(BotLevel.none)
                    Text(BotLevel.ask.label).tag(BotLevel.ask)
                    Text(BotLevel.work.label).tag(BotLevel.work)
                }
                .labelsHidden()
            }
        }
        .frame(minHeight: Control.hitArea.points)
    }

    private func folderRow(_ folder: BotFolderSummary) -> some View {
        HStack(spacing: layout[Space.sibling]) {
            Image(systemName: folder.lead != nil ? "network" : "folder")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                Text(verbatim: folder.lead ?? folder.path)
                    .lineLimit(1)
                if let machineName = folder.machineName {
                    Text(verbatim: machineName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: layout[Space.sibling])
            Button(role: .destructive) {
                removeFolder(folder)
            } label: {
                Image(systemName: "xmark")
                    .frame(minWidth: Control.hitArea.points, minHeight: Control.hitArea.points)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(folder.lead ?? folder.path)")
        }
        .frame(minHeight: Control.hitArea.points)
    }

    private func openSession() {
        Task {
            do {
                let key = try await store.openBotChannel(machine: machine, channel: channelId)
                open(.session(key))
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func setLevel(account: String, level: BotLevel) {
        Task {
            do {
                try await store.changeBotChannel(
                    machine: machine,
                    channel: channelId,
                    edit: .level(account: account, level: level)
                )
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func removeFolder(_ folder: BotFolderSummary) {
        Task {
            do {
                try await store.changeBotChannel(
                    machine: machine,
                    channel: channelId,
                    edit: .canRead(machine: folder.machine, path: folder.path, allowed: false)
                )
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func confirmRemove(name: String) {
        Task {
            do {
                let part = BotPartKind.channel(id: channelId)
                let removal = try await store.botRemoval(machine: machine, part: part)
                deleteTarget = BotDeleteSheet.Target(machine: machine, part: part, name: name, removal: removal)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private extension BotFolderSummary {
    var folderKey: String {
        if let machine { return "\(machine):\(path)" }
        return path
    }
}

private extension BotLevel {
    var label: String {
        switch self {
        case .none: "No access"
        case .ask: "Can ask"
        case .work: "Can start work"
        }
    }
}

// MARK: - Add Account Sheet

private struct BotAddAccountSheet: View {
    let machine: String
    let channelId: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    @State private var writers: [BotAccountSummary]?
    @State private var problem: String?
    @State private var addingId: String?

    var body: some View {
        NavigationStack {
            List {
                if let problem {
                    ProblemLabel(problem)
                } else if let writers {
                    let available = writers.filter { $0.level == .none }
                    if available.isEmpty {
                        Text("Nobody else wrote here lately")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(available, id: \.id) { account in
                            Button {
                                add(account.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: layout[Row.detail]) {
                                        Text(verbatim: account.name)
                                            .lineLimit(1)
                                        Text(verbatim: account.id)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if addingId == account.id { ProgressView() }
                                }
                                .frame(minHeight: Control.hitArea.points)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .disabled(addingId != nil)
                        }
                    }
                } else {
                    HStack(spacing: layout[Space.sibling]) {
                        ProgressView()
                        Text("Loading…").foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Add account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                do {
                    writers = try await store.botChannelWriters(machine: machine, channel: channelId)
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func add(_ accountId: String) {
        addingId = accountId
        Task {
            do {
                try await store.changeBotChannel(
                    machine: machine,
                    channel: channelId,
                    edit: .level(account: accountId, level: .ask)
                )
                dismiss()
            } catch {
                problem = error.localizedDescription
                addingId = nil
            }
        }
    }
}

// MARK: - Add Folder Sheet (own machine + linked machines when sharesFolders)

struct BotAddFolderSheet: View {
    let machine: String
    let channelId: String
    let sharesFolders: Bool
    let existing: [BotFolderSummary]

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    struct Offer: Identifiable {
        let id: String
        let daemonId: String?
        let machineLabel: String?
        let path: String
        let name: String
    }

    @State private var offers: [Offer]?
    @State private var problem: String?
    @State private var addingId: String?

    var body: some View {
        NavigationStack {
            List {
                if let problem {
                    ProblemLabel(problem)
                } else if let offers {
                    if offers.isEmpty {
                        Text("No folders to add")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(offers) { offer in
                            Button {
                                add(offer)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: layout[Row.detail]) {
                                        Text(verbatim: offer.name)
                                            .lineLimit(1)
                                        Text(verbatim: [offer.path, offer.machineLabel].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if addingId == offer.id { ProgressView() }
                                }
                                .frame(minHeight: Control.hitArea.points)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .disabled(addingId != nil)
                        }
                    }
                } else {
                    HStack(spacing: layout[Space.sibling]) {
                        ProgressView()
                        Text("Loading…").foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Add folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await loadOffers() }
        }
    }

    private func loadOffers() async {
        let existingKeys = Set(existing.map(\.folderKey))
        var targets: [(machine: String, daemonId: String?, label: String?)] = [(machine, nil, nil)]
        if sharesFolders {
            for entry in store.bots where entry.machine != machine && entry.sharesFolders {
                if let daemonId = entry.daemonId {
                    targets.append((entry.machine, daemonId, store.machine(entry.machine)?.label ?? entry.machine))
                }
            }
        }
        var collected: [Offer] = []
        for target in targets {
            let choices: StartChoices
            do {
                choices = try await store.startChoices(on: target.machine)
            } catch {
                // A failed read is not an empty folder list: Start already
                // reports the same call this way.
                problem = store.words(of: error)
                return
            }
            for project in choices.projects {
                let key = target.daemonId.map { "\($0):\(project.path)" } ?? project.path
                guard !existingKeys.contains(key) else { continue }
                collected.append(Offer(
                    id: key,
                    daemonId: target.daemonId,
                    machineLabel: target.label,
                    path: project.path,
                    name: project.name
                ))
            }
        }
        offers = collected
    }

    private func add(_ offer: Offer) {
        addingId = offer.id
        Task {
            do {
                try await store.changeBotChannel(
                    machine: machine,
                    channel: channelId,
                    edit: .canRead(machine: offer.daemonId, path: offer.path, allowed: true)
                )
                dismiss()
            } catch {
                problem = error.localizedDescription
                addingId = nil
            }
        }
    }
}
