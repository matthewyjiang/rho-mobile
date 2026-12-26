#if DEBUG
import Foundation
import RhoMobileCore

extension Fixtures {
    static let botStandInKey = SessionKey(machine: workstation, id: "bot:")
    static let botChatKey = SessionKey(machine: workstation, id: "s-bot-chat")
    static let botChannelEngKey = SessionKey(machine: workstation, id: "s-bot-ch-eng")
    static let botChannelRelKey = SessionKey(machine: workstation, id: "s-bot-ch-rel")

    static let sampleBot = BotSummary(
        name: "Mochi",
        face: .cat,
        chatSession: botChatKey.id,
        discord: BotDiscordSummary(
            appId: "123456789012345678",
            ownerName: "matt",
            inviteUrl: "https://discord.com/oauth2/authorize?client_id=123456789012345678",
            connection: .connected,
            serverCount: 1,
            channels: [
                BotChannelSummary(
                    id: "ch-eng",
                    name: "eng-help",
                    serverId: "srv-1",
                    serverName: "Rho Lab",
                    session: botChannelEngKey.id,
                    over: false,
                    missing: false,
                    lacks: nil,
                    accounts: [
                        BotAccountSummary(id: "u1", name: "matt", level: .work, owner: true, bot: false),
                        BotAccountSummary(id: "u2", name: "alex", level: .ask, owner: false, bot: false),
                    ],
                    folders: [
                        BotFolderSummary(
                            machine: nil,
                            machineName: nil,
                            path: "\(home)/Projects/rho",
                            lead: nil
                        ),
                        BotFolderSummary(
                            machine: "daemon-devbox",
                            machineName: "devbox",
                            path: "/srv/rho-ui",
                            lead: nil
                        ),
                    ]
                ),
                BotChannelSummary(
                    id: "ch-rel",
                    name: "releases",
                    serverId: "srv-1",
                    serverName: "Rho Lab",
                    session: botChannelRelKey.id,
                    over: false,
                    missing: false,
                    lacks: nil,
                    accounts: [
                        BotAccountSummary(id: "u1", name: "matt", level: .work, owner: true, bot: false),
                    ],
                    folders: [
                        BotFolderSummary(
                            machine: nil,
                            machineName: nil,
                            path: "\(home)/Projects/rho-mobile",
                            lead: nil
                        ),
                    ]
                ),
            ]
        ),
        removalWaits: nil
    )

    static let botsEmpty: [MachineBotEntry] = [
        MachineBotEntry(
            machine: workstation,
            sharesFolders: true,
            daemonId: "daemon-workstation",
            listing: .absent(removalWaits: nil)
        ),
        MachineBotEntry(
            machine: devbox,
            sharesFolders: false,
            daemonId: "daemon-devbox",
            listing: .absent(removalWaits: "Finishing removal on Discord")
        ),
    ]

    static let botsPresent: [MachineBotEntry] = [
        MachineBotEntry(
            machine: workstation,
            sharesFolders: true,
            daemonId: "daemon-workstation",
            listing: .present(bot: sampleBot)
        ),
        MachineBotEntry(
            machine: devbox,
            sharesFolders: false,
            daemonId: "daemon-devbox",
            listing: .absent(removalWaits: nil)
        ),
    ]

    static let botStandInRow = row(
        botStandInKey,
        [],
        "Mochi",
        mark: nil,
        ago: 2,
        pinned: true,
        bot: .chat(face: .cat, standIn: true)
    )

    static let botChatRow = row(
        botChatKey,
        [],
        "Mochi",
        mark: nil,
        ago: 2,
        pinned: true,
        bot: .chat(face: .cat, standIn: false)
    )

    static let botChannelEngRow = row(
        botChannelEngKey,
        [],
        "#eng-help",
        mark: mark(.working),
        ago: 1,
        bot: .channel(openChannelId: nil)
    )

    static let botChannelRelRow = row(
        botChannelRelKey,
        [],
        "#releases",
        mark: nil,
        ago: 14,
        bot: .channel(openChannelId: nil)
    )

    static let botChatTimeline: LoadedTimeline = timeline(
        [
            user("What did #eng-help ask about this morning?"),
            user("Keep an eye on #releases until the build finishes."),
        ],
        state: .idle,
        botChat: BotChat(
            rows: [
                .person(
                    entry: 0,
                    text: "What did #eng-help ask about this morning?",
                    images: [],
                    reaction: BotReaction(shown: "👍", label: "Reacted with 👍")
                ),
                .post(
                    entry: 1,
                    text: "Matt asked whether the release branch includes the new mascot renderer. I checked `rho-mobile` and replied with the commit SHA.",
                    mentions: "",
                    arrived: false
                ),
                .person(
                    entry: 2,
                    text: "Keep an eye on #releases until the build finishes.",
                    images: [],
                    reaction: nil
                ),
                .post(
                    entry: 3,
                    text: "Watching `#releases` now. I'll flag any failing check.",
                    mentions: "",
                    arrived: false
                ),
            ],
            activity: nil
        )
    )

    static let botChannelTimeline: LoadedTimeline = timeline(
        [user("Matt in #eng-help: does the release branch include the mascot?")],
        state: .idle,
        botChat: BotChat(
            rows: [
                .discord(
                    entry: 0,
                    messages: [
                        DiscordChatLine(name: "Sam", text: "morning", bot: false, avatarUrl: nil, memberAvatarUrl: nil),
                        DiscordChatLine(name: "Riley", text: "the build is green", bot: false, avatarUrl: nil, memberAvatarUrl: nil),
                        DiscordChatLine(name: "Mochi", text: "watching", bot: true, avatarUrl: nil, memberAvatarUrl: nil),
                        DiscordChatLine(name: "Alex", text: "thanks", bot: false, avatarUrl: nil, memberAvatarUrl: nil),
                        DiscordChatLine(
                            name: "Matt",
                            text: "does the release branch include the mascot?",
                            bot: false,
                            avatarUrl: nil,
                            memberAvatarUrl: nil
                        ),
                    ],
                    folded: 1,
                    olderLeftOut: true,
                    approval: nil,
                    reaction: BotReaction(shown: "👀", label: "Reacted with 👀")
                ),
                .post(
                    entry: 1,
                    text: "Yes. The release branch includes the mascot renderer.",
                    mentions: "@Matt",
                    arrived: false
                ),
            ],
            activity: nil
        )
    )

    /// A private turn that sent nothing. rho-ui shows that last reply as a
    /// bubble; any other agent text stays out of the chat.
    static let botUnsentTimeline: LoadedTimeline = timeline(
        [
            user("And now?"),
            agent("I wrote this."),
        ],
        state: .idle,
        botChat: BotChat(
            rows: [
                .person(entry: 0, text: "And now?", images: [], reaction: nil),
                .unsent(entry: 1, text: "I wrote this."),
            ],
            activity: nil
        )
    )

    static let botWorkingTimeline: LoadedTimeline = timeline(
        [user("Check whether the release branch is green.")],
        state: .running,
        since: 8,
        botChat: BotChat(
            rows: [
                .person(entry: 0, text: "Check whether the release branch is green.", images: [], reaction: nil),
            ],
            activity: .working
        )
    )

    static let botTypingTimeline: LoadedTimeline = timeline(
        [user("Tell #releases the build finished.")],
        state: .running,
        since: 4,
        botChat: BotChat(
            rows: [
                .person(entry: 0, text: "Tell #releases the build finished.", images: [], reaction: nil),
            ],
            activity: .typing
        )
    )

    static func listWithBotStandIn() -> SessionListing {
        var listing = list()
        let botIndex = UInt32(listing.rows.count)
        listing.rows.append(botStandInRow)
        listing.sections.insert(
            ListSection(
                id: "bot",
                header: nil,
                lines: [ListLine(
                    id: "session-\(botStandInKey.machine)/\(botStandInKey.id)",
                    item: .session(row: botIndex, activity: nil, channels: [])
                )]
            ),
            at: 0
        )
        return listing
    }

    static func listWithBot() -> SessionListing {
        var listing = list()
        let botIndex = UInt32(listing.rows.count)
        listing.rows.append(botChatRow)
        let engIndex = UInt32(listing.rows.count)
        listing.rows.append(botChannelEngRow)
        let relIndex = UInt32(listing.rows.count)
        listing.rows.append(botChannelRelRow)
        let botLine = ListLine(
            id: "session-\(botChatKey.machine)/\(botChatKey.id)",
            item: .session(row: botIndex, activity: nil, channels: [engIndex, relIndex])
        )
        listing.sections.insert(ListSection(id: "bot", header: nil, lines: [botLine]), at: 0)
        return listing
    }
}
#endif
