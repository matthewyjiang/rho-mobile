//! The `Client` against rho-ui-core's fake daemon behind its fake bridge,
//! as the app reaches a machine: `rho daemon serve --http` in front of a
//! daemon, a token handed in, and no model behind it. The client's calls
//! run on smol's executor, not Tokio, as Swift's drives them in the app.
//! A bridge whose certificate the OS refuses is a bare TLS server instead.

use std::{
    collections::HashMap,
    io::Read,
    net::TcpListener,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
    time::Duration,
};

use rho_mobile_core::{
    Activity, BridgeRefusal, Client, ClientError, ClientEvent, ConnectionFailure, ConnectionState,
    DetachReason, InputForm, InputReply, Machine, OptionKind, PromptKey, Resume, TranscriptEntry,
    TurnState,
};
use rho_ui_core::{
    fake_bridge::FakeBridge,
    fake_daemon::{Answers, FakeDaemon, JobLists, Script, TuiJob, TUI_SESSION},
    BridgeTarget, Daemon, DaemonTarget, SessionId,
};
use smol::block_on;

const TOKEN: &str = "rho_daemon_0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a";
const WAIT: Duration = Duration::from_secs(10);

/// A fake daemon behind a fake bridge that takes [`TOKEN`].
struct Machine1 {
    fake: FakeDaemon,
    bridge: FakeBridge,
}

impl Machine1 {
    fn start(script: Script) -> Self {
        let fake = FakeDaemon::start(script);
        let bridge = FakeBridge::start(fake.socket(), TOKEN);
        Self { fake, bridge }
    }

    fn machine(&self, token: &str) -> Machine {
        Machine {
            id: "devbox".to_owned(),
            address: self.bridge.address().to_string(),
            token: token.to_owned(),
        }
    }

    /// Another client of the daemon, as rho's terminal UI is.
    async fn other_client(&self) -> Daemon {
        let target =
            BridgeTarget::with_token(self.bridge.address(), TOKEN.parse().expect("a token"));
        let (daemon, _events) = Daemon::connect_running(DaemonTarget::Bridge(target))
            .await
            .expect("the other client connects");
        daemon
    }
}

/// A TLS server on 127.0.0.1 whose certificate signs itself, so no CA the
/// OS trusts vouches for it. It counts the connections it takes, and runs
/// until the test ends.
struct SelfSigned {
    port: u16,
    accepted: Arc<AtomicUsize>,
}

impl SelfSigned {
    #[expect(deprecated, reason = "ring, as rho-ui-core's TLS is")]
    fn start() -> Self {
        use rustls::{
            crypto::ring,
            pki_types::{PrivateKeyDer, PrivatePkcs8KeyDer},
            ServerConfig, ServerConnection, StreamOwned,
        };

        let rcgen::CertifiedKey { cert, signing_key } =
            rcgen::generate_simple_self_signed(vec!["127.0.0.1".to_owned()])
                .expect("a certificate");
        let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(signing_key.serialize_der()));
        let config = Arc::new(
            ServerConfig::builder_with_provider(Arc::new(ring::default_provider()))
                .with_safe_default_protocol_versions()
                .expect("TLS versions")
                .with_no_client_auth()
                .with_single_cert(vec![cert.der().clone()], key)
                .expect("a server configuration"),
        );
        let listener = TcpListener::bind("127.0.0.1:0").expect("a port");
        let port = listener.local_addr().expect("an address").port();
        let accepted = Arc::new(AtomicUsize::new(0));
        let counted = Arc::clone(&accepted);
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                counted.fetch_add(1, Ordering::SeqCst);
                let connection =
                    ServerConnection::new(Arc::clone(&config)).expect("a TLS connection");
                // Runs the handshake until the client refuses it.
                let _ = StreamOwned::new(connection, stream).read(&mut [0; 1]);
            }
        });
        Self { port, accepted }
    }
}

/// Reads events until `want` picks one, failing the test after [`WAIT`].
async fn until<T>(
    client: &Client,
    what: &str,
    mut want: impl FnMut(ClientEvent) -> Option<T>,
) -> T {
    let read = async {
        loop {
            if let Some(found) = want(client.next_event().await) {
                return found;
            }
        }
    };
    within(what, read).await
}

async fn within<T>(what: &str, future: impl std::future::Future<Output = T>) -> T {
    let timeout = async {
        smol::Timer::after(WAIT).await;
        None
    };
    smol::future::or(async { Some(future.await) }, timeout)
        .await
        .unwrap_or_else(|| panic!("{what} took over {WAIT:?}"))
}

async fn connected(client: &Client) {
    until(client, "connected", |event| match event {
        ClientEvent::Connection {
            state: ConnectionState::Connected,
            ..
        } => Some(()),
        _ => None,
    })
    .await;
}

/// The last agent reply of `session`'s transcript, once its turn is idle.
async fn idle_reply(client: &Client, session: &str) -> String {
    until(client, "the turn's end", |event| match event {
        ClientEvent::TurnChanged {
            state: TurnState::Idle,
            session: id,
            ..
        } if id == session => Some(()),
        _ => None,
    })
    .await;
    let transcript = client.transcript("devbox", session).expect("attached");
    match transcript.entries.last() {
        Some(TranscriptEntry::Agent { text }) => text.clone(),
        other => panic!("the transcript ends in {other:?}"),
    }
}

/// The next question the session asks.
async fn asked(client: &Client) -> rho_mobile_core::InputPrompt {
    until(client, "a request", |event| match event {
        ClientEvent::InputAsked { input, .. } => Some(input),
        _ => None,
    })
    .await
}

/// The client connects through the bridge with the token handed in, and
/// lists the machine's sessions: one waiting on a person first, then one
/// working, then the rest, newest first.
#[test]
fn connects_and_lists_needs_you_first() {
    let machine = Machine1::start(Script {
        tui_job: TuiJob::Running,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "s1").await.expect("s1 attaches");
        client
            .prompt("devbox", "s1", "list files", &PromptKey::new())
            .await
            .expect("the prompt starts a turn");
        let rows = until(&client, "s1 needs you", |event| match event {
            ClientEvent::SessionsChanged { rows }
                if rows
                    .iter()
                    .any(|row| row.id == "s1" && row.activity == Activity::NeedsYou) =>
            {
                Some(rows)
            }
            _ => None,
        })
        .await;
        let order: Vec<(&str, Activity)> = rows
            .iter()
            .map(|row| (row.id.as_str(), row.activity))
            .collect();
        assert_eq!(order[0], ("s1", Activity::NeedsYou), "{order:?}");
        assert_eq!(order[1], (TUI_SESSION, Activity::Working), "{order:?}");
        assert!(
            order[2..]
                .iter()
                .all(|(_, activity)| *activity == Activity::Idle),
            "{order:?}"
        );
        assert!(order.iter().any(|(id, _)| *id == "old"), "{order:?}");
        assert!(rows.iter().all(|row| row.machine == "devbox"));
        assert_eq!(client.sessions(), rows, "the list as it stands");
    });
}

/// Attaching replays a saved session whole, each part as the phone shows
/// it: user and agent messages, thoughts, and tool calls in one line with
/// their output folded.
#[test]
fn streams_a_saved_transcript() {
    let machine = Machine1::start(Script {
        replay_turns: 2,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "old").await.expect("old attaches");
        let (resume, transcript) = until(&client, "the replay", |event| match event {
            ClientEvent::TranscriptReplaced {
                session,
                resume,
                transcript,
                ..
            } if session == "old" => Some((resume, transcript)),
            _ => None,
        })
        .await;
        assert_eq!(resume, Resume::Reset, "a first attach replays it all");
        let entries = &transcript.entries;
        assert_eq!(
            entries[0],
            TranscriptEntry::Agent {
                text: "replayed".to_owned()
            }
        );
        let has = |kind: fn(&TranscriptEntry) -> bool| entries.iter().filter(|e| kind(e)).count();
        assert_eq!(
            has(|e| matches!(e, TranscriptEntry::User { .. })),
            2,
            "{entries:#?}"
        );
        assert!(
            has(|e| matches!(e, TranscriptEntry::Thought { .. })) >= 2,
            "{entries:#?}"
        );
        assert!(
            has(|e| matches!(e, TranscriptEntry::Tool { .. })) >= 6,
            "{entries:#?}"
        );
        assert!(
            entries.iter().any(|entry| matches!(
                entry,
                TranscriptEntry::Tool { line, output, .. } if !line.is_empty() && !output.is_empty()
            )),
            "a tool call with its output folded: {entries:#?}"
        );
        assert_eq!(transcript.state, TurnState::Idle);
        assert_eq!(
            client.transcript("devbox", "old").expect("attached"),
            transcript
        );
    });
}

/// A prompt runs a turn through an approval: the request comes with Allow
/// once first, the answer lets the tool run, the request resolves, and the
/// reply streams in entry by entry.
#[test]
fn prompts_and_answers_an_approval() {
    let machine = Machine1::start(Script::default());
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "s1").await.expect("s1 attaches");
        let key = PromptKey::new();
        client
            .prompt("devbox", "s1", "list files", &key)
            .await
            .expect("the prompt starts a turn");
        // Sent again with its key, as after a dropped socket: no second turn.
        client
            .prompt("devbox", "s1", "list files", &key)
            .await
            .expect("the same turn");
        assert_eq!(machine.fake.prompts("s1"), 1, "one turn for one key");

        let request = asked(&client).await;
        assert_eq!(request.title, "Run `ls`?");
        assert!(request.for_person);
        let InputForm::Choices { choices, .. } = &request.form else {
            panic!("an approval is answered by choosing: {request:?}");
        };
        assert_eq!(choices[0].id, "allow-once");
        assert_eq!(choices[0].kind, OptionKind::Accept);
        let transcript = client.transcript("devbox", "s1").expect("attached");
        assert_eq!(transcript.inputs, vec![request.clone()]);

        client
            .answer(
                "devbox",
                "s1",
                request.id,
                InputReply::Choice {
                    id: "allow-once".to_owned(),
                    text: String::new(),
                },
            )
            .await
            .expect("the answer lands");
        until(&client, "the request resolved", |event| match event {
            ClientEvent::InputResolved { input, .. } if input == request.id => Some(()),
            _ => None,
        })
        .await;
        assert_eq!(idle_reply(&client, "s1").await, "you chose allow_once");
    });
}

/// A request's id is the daemon's own, so two clients following one
/// session name it alike, and the second can answer what the first was
/// shown. Only while the daemon has the session loaded: nothing here keeps
/// an id longer.
#[test]
fn a_requests_id_is_the_daemons_in_every_client() {
    let machine = Machine1::start(Script::default());
    let (first, second) = (Client::new(), Client::new());
    for client in [&first, &second] {
        client
            .connect(&machine.machine(TOKEN))
            .expect("a valid machine");
    }
    block_on(async {
        for client in [&first, &second] {
            connected(client).await;
            client.attach("devbox", "s1").await.expect("s1 attaches");
        }
        first
            .prompt("devbox", "s1", "list files", &PromptKey::new())
            .await
            .expect("the prompt starts a turn");
        let (seen, also) = (asked(&first).await, asked(&second).await);
        assert_eq!(seen.id, also.id, "one request, one id");
        second
            .answer(
                "devbox",
                "s1",
                seen.id,
                InputReply::Choice {
                    id: "allow-once".to_owned(),
                    text: String::new(),
                },
            )
            .await
            .expect("the other client answers by the first one's id");
        assert_eq!(idle_reply(&first, "s1").await, "you chose allow_once");
        let unknown = second
            .answer("devbox", "s1", seen.id, InputReply::Decline)
            .await;
        assert_eq!(unknown, Err(ClientError::UnknownInput { input: seen.id }));
    });
}

/// A questionnaire is answered as a form, by question ID; an answer that
/// names a choice the request doesn't offer is refused before it is sent.
#[test]
fn answers_a_questions_form() {
    let machine = Machine1::start(Script::default());
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "s1").await.expect("s1 attaches");
        client
            .prompt("devbox", "s1", "questions", &PromptKey::new())
            .await
            .expect("the prompt starts a turn");
        let request = asked(&client).await;
        let InputForm::Questions { questions, .. } = &request.form else {
            panic!("a questionnaire: {request:?}");
        };
        let ids: Vec<&str> = questions.iter().map(|q| q.id.as_str()).collect();
        assert_eq!(ids, ["lang", "checks"]);
        assert!(questions[0].required && questions[0].takes_text);
        assert!(questions[1].multiple);
        assert_eq!(questions[1].suggested, ["test"]);

        let wrong = client
            .answer(
                "devbox",
                "s1",
                request.id,
                InputReply::Choice {
                    id: "allow-once".to_owned(),
                    text: String::new(),
                },
            )
            .await;
        assert!(wrong.is_err(), "a questionnaire takes no choice");

        let answers = HashMap::from([
            ("lang".to_owned(), vec!["rust".to_owned()]),
            (
                "checks".to_owned(),
                vec!["clippy".to_owned(), "test".to_owned()],
            ),
        ]);
        client
            .answer(
                "devbox",
                "s1",
                request.id,
                InputReply::Questions { answers },
            )
            .await
            .expect("the answers land");
        let reply = idle_reply(&client, "s1").await;
        assert!(reply.starts_with("you answered"), "{reply}");
        assert!(reply.contains("lang=rust"), "{reply}");
        assert!(reply.contains("checks=clippy,test"), "{reply}");
    });
}

/// A WebSocket that goes dark stalls on the heartbeat: the client cuts it,
/// dials again, and attaches the open session from its cursor, so the
/// daemon sends only what it missed (`Tail`), and the session carries on.
#[test]
fn a_stalled_socket_redials_and_resumes_with_tail() {
    let machine = Machine1::start(Script {
        replay_turns: 1,
        ..Script::default()
    });
    let client = Client::new();
    let target =
        BridgeTarget::with_token(machine.bridge.address(), TOKEN.parse().expect("a token"))
            .with_stall_after(Duration::from_millis(400));
    client.connect_bridge("devbox", target);
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "old").await.expect("old attaches");
        until(&client, "the first replay", |event| {
            matches!(event, ClientEvent::TranscriptReplaced { .. }).then_some(())
        })
        .await;
        let before = client.transcript("devbox", "old").expect("attached");

        machine.bridge.stall();
        until(&client, "a stall", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Stalled,
                ..
            } => Some(()),
            _ => None,
        })
        .await;
        until(&client, "reconnecting", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Reconnecting,
                ..
            } => Some(()),
            _ => None,
        })
        .await;
        connected(&client).await;
        let (resume, transcript) = until(&client, "the reattach", |event| match event {
            ClientEvent::TranscriptReplaced {
                resume, transcript, ..
            } => Some((resume, transcript)),
            _ => None,
        })
        .await;
        assert_eq!(resume, Resume::Tail);
        assert_eq!(
            transcript.entries, before.entries,
            "nothing was replayed again"
        );
        assert_eq!(
            machine.fake.tails("old"),
            1,
            "the daemon sent only the tail"
        );
        assert_eq!(machine.fake.attaches("old"), 2);

        client
            .prompt("devbox", "old", "list files", &PromptKey::new())
            .await
            .expect("the session carries on over the fresh socket");
        let request = asked(&client).await;
        client
            .answer(
                "devbox",
                "old",
                request.id,
                InputReply::Choice {
                    id: "deny".to_owned(),
                    text: "not now".to_owned(),
                },
            )
            .await
            .expect("the answer lands");
        assert_eq!(idle_reply(&client, "old").await, "you chose deny: not now");
    });
}

/// The app coming to the foreground redials at once, though the connection
/// looked fine, then reads the session list afresh and attaches the open
/// session again with its cursor.
#[test]
fn resume_now_redials_and_reattaches() {
    let machine = Machine1::start(Script {
        replay_turns: 1,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "old").await.expect("old attaches");
        until(&client, "the first replay", |event| {
            matches!(event, ClientEvent::TranscriptReplaced { .. }).then_some(())
        })
        .await;
        let lists = machine.fake.job_lists();

        client.suspend();
        until(&client, "suspended", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Suspended,
                ..
            } => Some(()),
            _ => None,
        })
        .await;
        client.resume_now();
        connected(&client).await;
        let resume = until(&client, "the reattach", |event| match event {
            ClientEvent::TranscriptReplaced { resume, .. } => Some(resume),
            _ => None,
        })
        .await;
        assert_eq!(resume, Resume::Tail);
        until(&client, "a fresh list", |event| {
            matches!(event, ClientEvent::SessionsChanged { .. }).then_some(())
        })
        .await;
        assert!(
            machine.fake.job_lists() > lists,
            "the job list was read again"
        );
        assert_eq!(machine.bridge.asked("rho/hello"), 2);
    });
}

/// A token the bridge doesn't know is refused, says so, and isn't dialed
/// again until the app asks.
#[test]
fn a_refused_token_says_so() {
    let machine = Machine1::start(Script::default());
    let client = Client::new();
    let revoked = TOKEN.replace("0a", "0b");
    client
        .connect(&machine.machine(&revoked))
        .expect("a well-formed machine");
    block_on(async {
        let failure = until(&client, "a refusal", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Failed { failure },
                ..
            } => Some(failure),
            _ => None,
        })
        .await;
        assert_eq!(failure, ConnectionFailure::Refused(BridgeRefusal::Token));
    });
    assert_eq!(machine.bridge.asked("rho/hello"), 0);

    let malformed = Machine {
        token: "rho-ui".to_owned(),
        ..machine.machine(TOKEN)
    };
    assert!(client.connect(&malformed).is_err(), "not a bridge token");
}

/// A `wss://` bridge whose certificate the OS refuses is the user's to
/// fix: the first try says so, and isn't dialed again until the app asks.
#[test]
fn a_refused_certificate_says_so() {
    let server = SelfSigned::start();
    let client = Client::new();
    client.set_timing(Duration::from_millis(100), Duration::from_secs(5));
    client
        .connect(&Machine {
            id: "devbox".to_owned(),
            address: format!("wss://127.0.0.1:{}/ws", server.port),
            token: TOKEN.to_owned(),
        })
        .expect("a valid machine");
    block_on(async {
        let failure = until(&client, "a refusal", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Failed { failure },
                ..
            } => Some(failure),
            _ => None,
        })
        .await;
        assert!(
            matches!(
                &failure,
                ConnectionFailure::Refused(BridgeRefusal::Certificate { host, .. })
                    if host == "127.0.0.1"
            ),
            "{failure:?}"
        );
        // A redial would have dialed again by now.
        smol::Timer::after(Duration::from_millis(300)).await;
    });
    assert_eq!(server.accepted.load(Ordering::SeqCst), 1);
}

/// A machine the network can't reach is dialed again as each try ends
/// until the first connect's deadline, then said to be unreachable.
/// Shortened from 15 s: tokio's paused clock would jump to the deadline
/// while a try waits on rho-ui-core's own I/O runtime, which runs on real
/// time.
#[test]
fn a_first_connect_gives_up_at_its_deadline() {
    // A port nothing listens on: each try fails at once.
    let closed = TcpListener::bind("127.0.0.1:0").expect("a port");
    let port = closed.local_addr().expect("an address").port();
    drop(closed);
    let client = Client::new();
    client.set_timing(Duration::from_millis(100), Duration::from_millis(800));
    let started = std::time::Instant::now();
    client
        .connect(&Machine {
            id: "devbox".to_owned(),
            address: format!("ws://127.0.0.1:{port}/ws"),
            token: TOKEN.to_owned(),
        })
        .expect("a valid machine");
    block_on(async {
        let failure = until(&client, "giving up", |event| match event {
            ClientEvent::Connection {
                state: ConnectionState::Failed { failure },
                ..
            } => Some(failure),
            _ => None,
        })
        .await;
        assert!(
            matches!(&failure, ConnectionFailure::Failed(message) if message.contains("127.0.0.1")),
            "the last try's reason, in rho's words: {failure:?}"
        );
    });
    let took = started.elapsed();
    assert!(
        took >= Duration::from_millis(800) && took < Duration::from_secs(5),
        "gave up after {took:?}"
    );
}

/// Two machines in one client: each connects on its own, and the list
/// holds both machines' sessions, named by machine.
#[test]
fn several_machines_share_one_list() {
    let first = Machine1::start(Script::default());
    let second = Machine1::start(Script {
        tui_job: TuiJob::Running,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&first.machine(TOKEN))
        .expect("a valid machine");
    client
        .connect(&Machine {
            id: "laptop".to_owned(),
            ..second.machine(TOKEN)
        })
        .expect("a valid machine");
    block_on(async {
        let rows = until(&client, "both machines' rows", |event| match event {
            ClientEvent::SessionsChanged { rows }
                if rows.iter().any(|row| row.machine == "devbox")
                    && rows.iter().any(|row| row.machine == "laptop") =>
            {
                Some(rows)
            }
            _ => None,
        })
        .await;
        assert_eq!(
            (
                rows[0].machine.as_str(),
                rows[0].id.as_str(),
                rows[0].activity
            ),
            ("laptop", TUI_SESSION, Activity::Working),
            "{rows:?}"
        );
    });
    client.remove("laptop");
    assert!(client.sessions().iter().all(|row| row.machine == "devbox"));
}

/// A first connect whose deadline passes while a try's handshake is under
/// way lets that try finish: the deadline bounds starting tries, not one
/// that is getting through. Here it passes before any handshake could.
#[test]
fn a_handshake_under_way_at_the_deadline_connects() {
    let machine = Machine1::start(Script::default());
    let client = Client::new();
    client.set_timing(Duration::from_millis(100), Duration::ZERO);
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        let state = until(&client, "the first connect's end", |event| match event {
            ClientEvent::Connection {
                state: state @ (ConnectionState::Connected | ConnectionState::Failed { .. }),
                ..
            } => Some(state),
            _ => None,
        })
        .await;
        assert_eq!(state, ConnectionState::Connected);
    });
}

/// A daemon from before rho 3.10 pushes nothing of its jobs: the list is
/// read again on a timer, so a turn that starts shows.
#[test]
fn a_daemon_that_pushes_nothing_is_listed_again() {
    let machine = Machine1::start(Script {
        jobs: JobLists::Polled,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        until(&client, "the first list", |event| {
            matches!(event, ClientEvent::SessionsChanged { .. }).then_some(())
        })
        .await;
        client.attach("devbox", "s1").await.expect("s1 attaches");
        client
            .prompt("devbox", "s1", "list files", &PromptKey::new())
            .await
            .expect("the prompt starts a turn");
        until(&client, "s1 needs you", |event| match event {
            ClientEvent::SessionsChanged { rows }
                if rows
                    .iter()
                    .any(|row| row.id == "s1" && row.activity == Activity::NeedsYou) =>
            {
                Some(())
            }
            _ => None,
        })
        .await;
    });
}

/// A session that fell behind is attached again; when the daemon refuses
/// that, as for a session deleted meanwhile, the app is told, and the
/// session is no longer attached.
#[test]
fn a_failed_reattach_says_so() {
    let machine = Machine1::start(Script {
        replay_turns: 1,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        client.attach("devbox", "old").await.expect("old attaches");
        until(&client, "the replay", |event| {
            matches!(event, ClientEvent::TranscriptReplaced { .. }).then_some(())
        })
        .await;

        machine.fake.hold(Answers::Attaches);
        machine.fake.fall_behind(&SessionId::from("old"));
        within("the reattach", async {
            while machine.fake.waiting(Answers::Attaches) == 0 {
                smol::Timer::after(Duration::from_millis(10)).await;
            }
        })
        .await;
        let other = machine.other_client().await;
        other
            .delete_session(&SessionId::from("old"))
            .await
            .expect("nothing follows old now");
        machine.fake.release(Answers::Attaches);

        let reason = until(&client, "old detached", |event| match event {
            ClientEvent::SessionDetached {
                machine,
                session,
                reason,
            } if machine == "devbox" && session == "old" => Some(reason),
            _ => None,
        })
        .await;
        assert!(
            matches!(&reason, DetachReason::Failed { message } if !message.is_empty()),
            "{reason:?}"
        );
        assert_eq!(
            client.transcript("devbox", "old"),
            Err(ClientError::NotAttached {
                session: "old".to_owned()
            })
        );
    });
}

/// A session deleted while attached, here a fork whose session another
/// client deleted, tells the app so.
#[test]
fn a_deleted_session_says_so() {
    let machine = Machine1::start(Script {
        replay_turns: 1,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(async {
        connected(&client).await;
        let other = machine.other_client().await;
        let fork = other
            .fork_session(&SessionId::from("old"))
            .await
            .expect("old forks");
        let fork = fork.id().as_str().to_owned();
        client
            .attach("devbox", &fork)
            .await
            .expect("the fork attaches");
        until(&client, "the fork's replay", |event| match event {
            ClientEvent::TranscriptReplaced { session, .. } if session == fork => Some(()),
            _ => None,
        })
        .await;

        other
            .delete_session(&SessionId::from("old"))
            .await
            .expect("old, and with it its fork, is deleted");
        let reason = until(&client, "the fork detached", |event| match event {
            ClientEvent::SessionDetached {
                session, reason, ..
            } if session == fork => Some(reason),
            _ => None,
        })
        .await;
        assert_eq!(reason, DetachReason::Deleted);
        assert!(client.transcript("devbox", &fork).is_err());
    });
}

/// Applies `event` to `shown`, the transcript of `session` as the events
/// built it.
fn rebuild(shown: &mut Option<Vec<TranscriptEntry>>, session: &str, event: ClientEvent) {
    match event {
        ClientEvent::TranscriptReplaced {
            session: id,
            transcript,
            ..
        } if id == session => *shown = Some(transcript.entries),
        ClientEvent::EntryChanged {
            session: id,
            index,
            entry,
            ..
        } if id == session => {
            let entries = shown.as_mut().expect("the transcript before its entries");
            let index = usize::try_from(index).expect("an index");
            assert!(index <= entries.len(), "entry {index} of {}", entries.len());
            if index == entries.len() {
                entries.push(entry);
            } else {
                entries[index] = entry;
            }
        }
        _ => {}
    }
}

/// The events rebuild the transcript the client holds, though the app
/// attaches from its own thread while the daemon streams the session on
/// the client's: each event goes out in the order of the change it tells.
#[test]
fn events_rebuild_the_transcript_while_it_streams() {
    let machine = Arc::new(Machine1::start(Script {
        replay_turns: 1,
        ..Script::default()
    }));
    let client = Client::new();
    client
        .connect(&machine.machine(TOKEN))
        .expect("a valid machine");
    block_on(connected(&client));
    for _ in 0..3 {
        let streaming = Arc::clone(&machine);
        let stream = std::thread::spawn(move || {
            for _ in 0..50 {
                streaming.fake.work("old", 1);
                std::thread::sleep(Duration::from_millis(2));
            }
        });
        block_on(async {
            client.attach("devbox", "old").await.expect("old attaches");
            let mut shown: Option<Vec<TranscriptEntry>> = None;
            // Until the stream ended and the events caught up with it.
            within("the events catching up", async {
                loop {
                    let next = async { Some(client.next_event().await) };
                    let tick = async {
                        smol::Timer::after(Duration::from_millis(20)).await;
                        None
                    };
                    if let Some(event) = smol::future::or(next, tick).await {
                        rebuild(&mut shown, "old", event);
                    }
                    let held = client.transcript("devbox", "old").expect("attached");
                    if stream.is_finished() && shown.as_ref() == Some(&held.entries) {
                        break;
                    }
                }
            })
            .await;
            client.detach("devbox", "old").await.expect("old detaches");
            // What the attach routed before it detached is queued by now.
            while smol::future::poll_once(client.next_event()).await.is_some() {}
        });
        stream.join().expect("the stream ends");
    }
}

/// A machine removed takes its rows with it for good: its list, read on a
/// timer, writes none after.
#[test]
fn a_removed_machine_lists_nothing_more() {
    let first = Machine1::start(Script::default());
    let second = Machine1::start(Script {
        jobs: JobLists::Polled,
        tui_job: TuiJob::Running,
        ..Script::default()
    });
    let client = Client::new();
    client
        .connect(&first.machine(TOKEN))
        .expect("a valid machine");
    client
        .connect(&Machine {
            id: "laptop".to_owned(),
            ..second.machine(TOKEN)
        })
        .expect("a valid machine");
    block_on(async {
        until(&client, "the laptop's rows", |event| match event {
            ClientEvent::SessionsChanged { rows }
                if rows.iter().any(|row| row.machine == "laptop") =>
            {
                Some(())
            }
            _ => None,
        })
        .await;
        client.remove("laptop");
        // The list remove sends, after any sent before it with the laptop's.
        until(
            &client,
            "the list without the laptop",
            |event| match event {
                ClientEvent::SessionsChanged { rows }
                    if rows.iter().all(|row| row.machine != "laptop") =>
                {
                    Some(())
                }
                _ => None,
            },
        )
        .await;
        // A read already sent may still land.
        smol::Timer::after(Duration::from_millis(200)).await;
        let lists = second.fake.job_lists();
        // Past a few of the laptop's polls.
        let after = async {
            smol::Timer::after(Duration::from_secs(3)).await;
            None
        };
        let listed = async {
            loop {
                if let ClientEvent::SessionsChanged { rows } = client.next_event().await {
                    if rows.iter().any(|row| row.machine == "laptop") {
                        return Some(rows);
                    }
                }
            }
        };
        let listed = smol::future::or(listed, after).await;
        assert_eq!(listed, None, "rows of a removed machine");
        assert_eq!(second.fake.job_lists(), lists, "it isn't read any more");
    });
    assert!(client.sessions().iter().all(|row| row.machine == "devbox"));
}
