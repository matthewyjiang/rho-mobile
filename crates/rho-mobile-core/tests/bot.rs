//! Integration tests for bot state, daemon API wrappers, and session list
//! bot pinning/channel folding over rho-ui-core's fake daemon and bridge.

use std::{future::Future, time::Duration};

use rho_mobile_core::{
    BotChannelEdit, BotConnectionState, BotFace, BotLevel, BotListing, BotPartKind, Client,
    ClientEvent, ListBotKind, ListItem, Machine, MachineBotEntry,
};
use rho_ui_core::{
    fake_bridge::FakeBridge,
    fake_daemon::{BotMethods, FakeDaemon, Script, REFUSED_BOT_TOKEN},
};
use smol::block_on;

const TOKEN: &str = "rho_daemon_0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a";
const WAIT: Duration = Duration::from_secs(5);

async fn within<T>(what: &str, future: impl Future<Output = T>) -> T {
    let timeout = async {
        smol::Timer::after(WAIT).await;
        None
    };
    smol::future::or(async { Some(future.await) }, timeout)
        .await
        .unwrap_or_else(|| panic!("{what} took over {WAIT:?}"))
}

async fn wait_for_bots(
    client: &Client,
    mut check: impl FnMut(&[MachineBotEntry]) -> bool,
) -> Vec<MachineBotEntry> {
    let current = client.bots();
    if check(&current) {
        return current;
    }
    within("bot state", async {
        loop {
            let event = client.next_event().await;
            if let ClientEvent::BotsChanged { bots } = event {
                if check(&bots) {
                    return bots;
                }
            }
        }
    })
    .await
}

async fn connected_served(id: &str) -> (FakeDaemon, FakeBridge, Client) {
    let daemon = FakeDaemon::start(Script {
        bot: BotMethods::Served,
        ..Script::default()
    });
    let bridge = FakeBridge::set_up(&daemon, TOKEN);
    let client = Client::new();
    client
        .connect(&Machine {
            id: id.to_owned(),
            address: bridge.address().to_string(),
            token: TOKEN.to_owned(),
        })
        .expect("connect");
    wait_for_bots(&client, |bots| {
        bots.iter()
            .any(|b| b.machine == id && matches!(b.listing, BotListing::Absent { .. }))
    })
    .await;
    (daemon, bridge, client)
}

#[test]
fn bot_add_rename_and_session_list_pinning() {
    block_on(async {
        let (_daemon, _bridge, client) = connected_served("devbox").await;
        assert!(client.bots()[0].shares_folders);

        client
            .add_bot("devbox", "Helper".to_owned(), BotFace::Cat)
            .await
            .expect("add_bot");
        wait_for_bots(&client, |bots| {
            matches!(
                bots.first().map(|b| &b.listing),
                Some(BotListing::Present { bot }) if bot.name == "Helper" && bot.face == BotFace::Cat
            )
        })
        .await;

        let list = client.sessions();
        let first_item = &list.sections[0].lines[0].item;
        let ListItem::Session { row, channels, .. } = first_item else {
            panic!("expected bot session item first, got {first_item:?}");
        };
        let bot_row = &list.rows[usize::try_from(*row).expect("index")];
        assert_eq!(bot_row.id, "bot:");
        assert_eq!(bot_row.title, "Helper");
        assert_eq!(
            bot_row.bot,
            Some(ListBotKind::Chat {
                face: BotFace::Cat,
                stand_in: true,
            })
        );
        assert_eq!(channels, &Vec::<u32>::new());

        client
            .rename_bot("devbox", "Whiskers".to_owned())
            .await
            .expect("rename_bot");
        wait_for_bots(&client, |bots| {
            matches!(
                bots.first().map(|b| &b.listing),
                Some(BotListing::Present { bot }) if bot.name == "Whiskers"
            )
        })
        .await;
    });
}

async fn setup_discord_channel(client: &Client) -> String {
    client
        .add_bot("devbox", "Helper".to_owned(), BotFace::Bunny)
        .await
        .expect("add_bot");

    let err = client
        .add_bot_to_discord("devbox", REFUSED_BOT_TOKEN.to_owned())
        .await
        .expect_err("refused token should fail");
    assert!(
        err.to_string().contains("Discord"),
        "expected Discord refusal message, got {err}"
    );

    client
        .add_bot_to_discord("devbox", "valid-discord-token".to_owned())
        .await
        .expect("add_bot_to_discord");
    wait_for_bots(client, |bots| {
        matches!(
            bots.first().map(|b| &b.listing),
            Some(BotListing::Present { bot })
                if bot.discord.as_ref().is_some_and(|d| d.connection == BotConnectionState::Connected)
        )
    })
    .await;

    let visible = client.bot_channels("devbox").await.expect("bot_channels");
    let agents_id = visible
        .iter()
        .find(|c| c.name == "agents")
        .expect("agents channel")
        .id
        .clone();
    client
        .change_bot_channel("devbox", &agents_id, BotChannelEdit::Add)
        .await
        .expect("add channel");
    agents_id
}

#[test]
fn bot_discord_channels_and_removal() {
    block_on(async {
        let (_daemon, _bridge, client) = connected_served("devbox").await;
        let agents_id = setup_discord_channel(&client).await;

        let writers = client
            .bot_channel_writers("devbox", &agents_id)
            .await
            .expect("writers");
        let alex = writers
            .iter()
            .find(|w| w.name == "alex")
            .expect("alex writer");
        client
            .change_bot_channel(
                "devbox",
                &agents_id,
                BotChannelEdit::Level {
                    account: alex.id.clone(),
                    level: BotLevel::Ask,
                },
            )
            .await
            .expect("set level");
        client
            .change_bot_channel(
                "devbox",
                &agents_id,
                BotChannelEdit::CanRead {
                    machine: None,
                    path: "/tmp/project".to_owned(),
                    allowed: true,
                },
            )
            .await
            .expect("set can_read");

        let channel_session = client
            .open_bot_channel("devbox", &agents_id)
            .await
            .expect("open_bot_channel");
        assert_ne!(channel_session, "");
        let chat_session = client.open_bot("devbox").await.expect("open_bot");
        assert_ne!(chat_session, "");

        wait_for_bots(&client, |bots| {
            matches!(
                bots.first().map(|b| &b.listing),
                Some(BotListing::Present { bot })
                    if bot.chat_session.as_deref() == Some(chat_session.as_str())
                        && bot.discord.as_ref().is_some_and(|d| {
                            d.channels.iter().any(|c| {
                                c.id == agents_id && c.session.as_deref() == Some(channel_session.as_str())
                            })
                        })
            )
        })
        .await;

        let list = client.sessions();
        let ListItem::Session { row, channels, .. } = &list.sections[0].lines[0].item else {
            panic!("expected bot session item first");
        };
        let bot_row = &list.rows[usize::try_from(*row).expect("index")];
        assert_eq!(bot_row.id, chat_session);
        assert_eq!(channels.len(), 1);
        let ch_row = &list.rows[usize::try_from(channels[0]).expect("index")];
        assert_eq!(ch_row.title, "#agents");
        assert!(matches!(ch_row.bot, Some(ListBotKind::Channel { .. })));

        let preview = client
            .bot_removal("devbox", BotPartKind::Whole)
            .await
            .expect("bot_removal");
        assert!(preview.chat);
        assert!(preview.token);
        assert_eq!(preview.channel_conversations, 1);

        client.remove_bot("devbox").await.expect("remove_bot");
        wait_for_bots(&client, |bots| {
            matches!(
                bots.first().map(|b| &b.listing),
                Some(BotListing::Absent { .. })
            )
        })
        .await;
    });
}

#[test]
fn bot_too_old_and_removal_waits() {
    block_on(async {
        let old_daemon = FakeDaemon::start(Script {
            bot: BotMethods::Missing,
            ..Script::default()
        });
        let old_bridge = FakeBridge::set_up(&old_daemon, TOKEN);

        let new_daemon = FakeDaemon::start(Script {
            bot: BotMethods::Served,
            ..Script::default()
        });
        new_daemon.hold_bot_removal(Some("Removing old folder…"));
        let new_bridge = FakeBridge::set_up(&new_daemon, TOKEN);

        let client = Client::new();
        client
            .connect(&Machine {
                id: "old".to_owned(),
                address: old_bridge.address().to_string(),
                token: TOKEN.to_owned(),
            })
            .expect("connect old");
        client
            .connect(&Machine {
                id: "new".to_owned(),
                address: new_bridge.address().to_string(),
                token: TOKEN.to_owned(),
            })
            .expect("connect new");

        let bots = wait_for_bots(&client, |bots| {
            bots.iter()
                .any(|b| b.machine == "old" && matches!(b.listing, BotListing::TooOld))
                && bots.iter().any(|b| {
                    b.machine == "new"
                        && matches!(
                            &b.listing,
                            BotListing::Absent { removal_waits: Some(why) } if why == "Removing old folder…"
                        )
                })
        })
        .await;
        assert_eq!(bots.len(), 2);
    });
}
