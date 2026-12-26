import RhoMobileCore
import SwiftUI

/// Settings -> Bot: lists each connected machine's bot, Discord status, and
/// channels, with add/rename/Discord/channel/delete flows.
struct BotView: View {
    @Environment(Store.self) private var store
    @ScaledLayout private var layout

    @State var addSheet: BotAddSheet.Start?
    @State private var renameTarget: (machine: String, name: String)?
    @State private var discordTarget: BotDiscordSheet.Target?
    @State private var addChannelMachine: String?
    @State private var deleteTarget: BotDeleteSheet.Target?
    @State private var actionProblem: String?

    var open: (Route) -> Void = { _ in }

    init(addSheet: BotAddSheet.Start? = nil, open: @escaping (Route) -> Void = { _ in }) {
        _addSheet = State(initialValue: addSheet)
        self.open = open
    }

    var body: some View {
        List {
            if store.bots.isEmpty {
                Section {
                    if store.machines.isEmpty {
                        Text("No machines paired")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not connected")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(store.bots, id: \.machine) { entry in
                    machineSection(entry)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Bot")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $addSheet) { start in
            BotAddSheet(start: start)
        }
        .sheet(
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            if let target = renameTarget {
                BotRenameSheet(machine: target.machine, currentName: target.name)
            }
        }
        .sheet(item: $discordTarget) { target in
            BotDiscordSheet(target: target)
        }
        .sheet(
            isPresented: Binding(
                get: { addChannelMachine != nil },
                set: { if !$0 { addChannelMachine = nil } }
            )
        ) {
            if let machine = addChannelMachine {
                BotAddChannelSheet(machine: machine)
            }
        }
        .sheet(item: $deleteTarget) { target in
            BotDeleteSheet(target: target)
        }
        .alert(
            "Bot action failed",
            isPresented: Binding(
                get: { actionProblem != nil },
                set: { if !$0 { actionProblem = nil } }
            ),
            presenting: actionProblem
        ) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem)
        }
    }

    private func machineLabel(_ machine: String) -> String {
        store.machine(machine)?.label ?? machine
    }

    @ViewBuilder
    private func machineSection(_ entry: MachineBotEntry) -> some View {
        let header = store.bots.count > 1 ? machineLabel(entry.machine) : nil
        Section {
            switch entry.listing {
            case .reading:
                HStack(spacing: layout[Space.sibling]) {
                    ProgressView()
                    Text("Loading…")
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: Control.hitArea.points)
            case .tooOld:
                Text("Update Rho to add a bot")
                    .foregroundStyle(.secondary)
                    .frame(minHeight: Control.hitArea.points)
            case let .failed(why):
                ProblemLabel(why)
                    .frame(minHeight: Control.hitArea.points)
            case let .absent(removalWaits):
                absentContent(machine: entry.machine, removalWaits: removalWaits)
            case let .present(bot):
                presentContent(entry: entry, bot: bot)
            }
        } header: {
            if let header {
                Text(verbatim: header)
            }
        }
    }

    @ViewBuilder
    private func absentContent(machine: String, removalWaits: String?) -> some View {
        Button {
            addSheet = BotAddSheet.Start(machine: machine)
        } label: {
            Label("Add bot…", systemImage: "plus")
                .foregroundStyle(removalWaits == nil ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                .contentShape(.rect)
        }
        .disabled(removalWaits != nil)
        .accessibilityIdentifier("bot-add-\(machine)")

        if let removalWaits {
            removalWaitsRow(removalWaits)
        }
    }

    @ViewBuilder
    private func presentContent(entry: MachineBotEntry, bot: BotSummary) -> some View {
        botHeaderRow(machine: entry.machine, bot: bot)

        if let removalWaits = bot.removalWaits {
            removalWaitsRow(removalWaits)
        }

        if let discord = bot.discord {
            discordRows(entry: entry, bot: bot, discord: discord)
        } else {
            Button {
                discordTarget = BotDiscordSheet.Target(machine: entry.machine, botName: bot.name, replaces: false)
            } label: {
                Label("Add to Discord…", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                    .contentShape(.rect)
            }
            .disabled(bot.removalWaits != nil)
        }
    }

    private func botHeaderRow(machine: String, bot: BotSummary) -> some View {
        let status = discordStatus(bot.discord?.connection)
        return HStack(spacing: layout[Space.group]) {
            Button {
                openPrivateChat(machine: machine)
            } label: {
                HStack(spacing: layout[Space.group]) {
                    BotFaceIcon(face: bot.face, size: BotFaceSize.row)
                    VStack(alignment: .leading, spacing: layout[Row.detail]) {
                        Text(verbatim: bot.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(status.text)
                            .font(.subheadline)
                            .foregroundStyle(status.isError ? Color.red : .secondary)
                            .lineLimit(1)
                        if let reason = status.reason {
                            Text(verbatim: reason)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: layout[Space.sibling])
                }
                .frame(minHeight: Control.hitArea.points)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Message \(bot.name)")

            Menu {
                Button("Rename…") {
                    renameTarget = (machine, bot.name)
                }
                if let discord = bot.discord {
                    if let url = URL(string: discord.inviteUrl) {
                        Link("Add to server", destination: url)
                    }
                    Button("Replace token…") {
                        discordTarget = BotDiscordSheet.Target(machine: machine, botName: bot.name, replaces: true)
                    }
                    .disabled(bot.removalWaits != nil)
                }
                Button("Delete…", role: .destructive) {
                    confirmDelete(machine: machine, part: .whole, name: bot.name)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: Control.hitArea.points, minHeight: Control.hitArea.points)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More actions for \(bot.name)")
        }
    }

    @ViewBuilder
    private func discordRows(entry: MachineBotEntry, bot: BotSummary, discord: BotDiscordSummary) -> some View {
        if case .refused = discord.connection {
            Button {
                discordTarget = BotDiscordSheet.Target(machine: entry.machine, botName: bot.name, replaces: true)
            } label: {
                Label("Replace token…", systemImage: "key")
                    .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                    .contentShape(.rect)
            }
            .disabled(bot.removalWaits != nil)
        } else if discord.connection == .connected, discord.serverCount == 0, let url = URL(string: discord.inviteUrl) {
            Link(destination: url) {
                Label("Add to server", systemImage: "arrow.up.right.square")
                    .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
            }
        }

        ForEach(discord.channels, id: \.id) { channel in
            NavigationLink {
                BotChannelDetailView(
                    machine: entry.machine,
                    channelId: channel.id,
                    sharesFolders: entry.sharesFolders,
                    open: open
                )
            } label: {
                channelRowLabel(channel)
            }
        }

        Button {
            addChannelMachine = entry.machine
        } label: {
            Label("Add channel…", systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                .contentShape(.rect)
        }
        .disabled(bot.removalWaits != nil)
    }

    private func channelRowLabel(_ channel: BotChannelSummary) -> some View {
        let subtitle: (text: String, warning: Bool) = if channel.missing {
            ("Deleted, or the bot can't see it", true)
        } else if let lacks = channel.lacks {
            ("Needs \(lacks)", true)
        } else {
            (
                channel.accounts
                    .map { $0.owner ? "You" : $0.name }
                    .joined(separator: ", "),
                false
            )
        }
        return VStack(alignment: .leading, spacing: layout[Row.detail]) {
            HStack(spacing: layout[Space.sibling]) {
                Text(verbatim: "#\(channel.name)")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(verbatim: channel.serverName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !subtitle.text.isEmpty {
                Text(verbatim: subtitle.text)
                    .font(.subheadline)
                    .foregroundStyle(subtitle.warning ? Color.orange : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points, alignment: .leading)
    }

    private func removalWaitsRow(_ why: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: layout[Space.sibling]) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: "Not all deleted yet: \(why)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: Control.hitArea.points, alignment: .leading)
    }

    private func discordStatus(_ connection: BotConnectionState?) -> (text: String, reason: String?, isError: Bool) {
        switch connection {
        case nil: ("Not on Discord", nil, false)
        case .connecting: ("Discord · Connecting…", nil, false)
        case .connected: ("Discord · Connected", nil, false)
        case let .offline(reason): ("Discord · Offline", reason, true)
        case let .refused(reason): ("Discord · Not connected", reason, true)
        case .unknown: ("Discord · Not connected", nil, false)
        }
    }

    private func openPrivateChat(machine: String) {
        Task {
            do {
                let key = try await store.openBot(machine: machine)
                open(.session(key))
            } catch {
                actionProblem = error.localizedDescription
            }
        }
    }

    private func confirmDelete(machine: String, part: BotPartKind, name: String) {
        Task {
            do {
                let removal = try await store.botRemoval(machine: machine, part: part)
                deleteTarget = BotDeleteSheet.Target(machine: machine, part: part, name: name, removal: removal)
            } catch {
                actionProblem = error.localizedDescription
            }
        }
    }
}
