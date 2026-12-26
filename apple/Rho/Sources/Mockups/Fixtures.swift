#if DEBUG
import Foundation
import RhoMobileCore

/// The data the mockups show: what `Client` events would leave in the
/// store, written by hand.
enum Fixtures {
    /// One fixed clock, so every shot says the same ages.
    static let now = Date(timeIntervalSince1970: 1_796_550_000)
    static let t = Int64(now.timeIntervalSince1970)

    static let workstation = "workstation"
    static let devbox = "devbox"

    static let machines = [
        MachineSummary(id: workstation, label: "workstation", address: "wss://workstation.tail1234.ts.net/ws", state: .connected, canPush: true, pushOn: true, linksMachines: true),
        MachineSummary(id: devbox, label: "devbox", address: "ws://100.75.54.239:8767/ws", state: .connected, canPush: true),
    ]

    static let joinMixed: [JoinRow] = [
        JoinRow(id: "00000000-0000-4000-8000-000000000001", name: "mac-studio", step: .added),
        JoinRow(id: "00000000-0000-4000-8000-000000000002", name: "build-box", step: .adding),
        JoinRow(id: "00000000-0000-4000-8000-000000000003", name: "lab-gpu-1", step: .notAdded(reason: .asleep)),
        JoinRow(id: "00000000-0000-4000-8000-000000000004", name: "vault", step: .notAdded(reason: .pairDirectly)),
    ]

    static let joinFailures: [JoinRow] = [
        JoinRow(
            id: "00000000-0000-4000-8000-000000000005",
            name: "nas",
            step: .notAdded(reason: .unreachable(address: "wss://nas.tail1234.ts.net/ws", reason: "Connection refused"))
        ),
        JoinRow(id: "00000000-0000-4000-8000-000000000006", name: "mini", step: .notAdded(reason: .expired)),
        JoinRow(id: "00000000-0000-4000-8000-000000000007", name: "vps", step: .notAdded(reason: .needsUpdate)),
        JoinRow(id: "00000000-0000-4000-8000-000000000008", name: "edge", step: .notAdded(reason: .vouchBlocked)),
        JoinRow(
            id: "00000000-0000-4000-8000-000000000009",
            name: "pi",
            step: .notAdded(reason: .failed(reason: "the connection closed"))
        ),
    ]

    static let flaky = SessionKey(machine: workstation, id: "s-flaky")
    static let blog = SessionKey(machine: devbox, id: "s-blog")
    static let tally = SessionKey(machine: workstation, id: "s-tally")
    static let tool = SessionKey(machine: workstation, id: "s-tool")
    static let subagent = SessionKey(machine: workstation, id: "sub-1")

    // MARK: Timelines

    /// A finished turn and a running one: the fix, its test, and the
    /// tests running.
    static let tallyRunning = timeline(tallyTesting, state: .running, since: 31, took: [tallyTook[0]])

    /// The same, waiting to ask the provider again.
    static let tallyRetrying = timeline(
        tallyTesting, state: .running, since: 31,
        delay: .retrying(reason: .rateLimit, until: Date(timeIntervalSince1970: TimeInterval(t + 12))),
        took: [tallyTook[0]]
    )

    /// The tally rows while its tests run.
    private static let tallyTesting = tallyRows + [tallyEdits(tests: tool(
        "cargo test -p tally", .execute, status: .running,
        body: .text(text: "   Compiling tally v0.3.1\n    Finished test profile in 2.31s\n     Running tests/top.rs")
    ))]

    /// The same, finished: the tests passed and the reply is in.
    static let tallyDone = timeline(
        tallyRows + [
            tallyEdits(tests: tool("cargo test -p tally", .execute, body: .text(text: "running 7 tests\ntest breaks_ties_alphabetically ... ok\ntest keeps_the_first_words_of_a_cut_tie ... ok\n\ntest result: ok. 7 passed; 0 failed"))),
            agent("Words with the same count now come out in alphabetical order, so `tally --top 5 notes.md` prints the same thing every run.\n\n**The test** is `breaks_ties_alphabetically`. It also checks that when the `--top N` cut-off falls inside a tie, the alphabetically first words are kept. All 7 tests pass."),
        ],
        state: .idle,
        took: tallyTook
    )

    /// Steps whose lines outrun the phone's width: a row of them, then a
    /// live one showing its newest.
    static let longSteps = timeline([
        user("Why does the session reconnect twice?"),
        work("Made 1 edit, ran 1 command, and performed 1 other action", lead: .tool(.edit), [
            thought("Tracing the second reconnect through the heartbeat and its stall timer", "**Tracing the second reconnect through the heartbeat and its stall timer**\n\nThe heartbeat declares a stall while the first redial is still running."),
            tool("read_file(crates/rho-mobile-core/src/connection/heartbeat.rs:120-184)", .read, facts: [.stat("65 lines")]),
            tool("str_replace(crates/rho-mobile-core/src/connection/heartbeat.rs)", .edit, facts: [.changed(added: 128, removed: 46)], diffs: [sortDiff]),
            tool("cargo test --locked -p rho-mobile-core --test client redials_after_a_stall", .execute, body: .text(text: "test result: ok. 1 passed; 0 failed")),
        ]),
        agent("The redial now holds the stall timer. Running the rest of the tests."),
        work("Ran 1 command and searched code 1 time", lead: .tool(.execute), [
            tool("grep(stall_timer, crates)", .search, facts: [.stat("3 matches")]),
            tool("cargo test --locked --workspace --all-targets -- --nocapture reconnect", .execute, status: .running),
        ]),
    ], state: .running, since: 31)

    // The initial window cuts through a work run, with no later prompt.
    static func workHistory(from first: Int) -> LoadedTimeline {
        let steps = (max(1, first) ... 4).map { tool("read_file(part-\($0).rs)", .read) }
        var rows = [work("Read \(steps.count) files", lead: .tool(.read), steps)]
        if first == 0 { rows.insert(user("Check the parser."), at: 0) }
        rows.append(tallyLong.rows.last!)
        return timeline(rows, state: .idle, firstEntry: UInt32(first), earlier: first == 0 ? nil : 1)
    }

    static func history(from start: Int) -> LoadedTimeline {
        let rows = (start ... 15).flatMap { run in
            [
                user("Check run \(run)."),
                work("Read 1 file", lead: .tool(.read), [tool("read_file(run-\(run).log)", .read)]),
                agent("Run \(run) passed. The tie at the cut-off keeps the first word in alphabetical order."),
            ]
        }
        return timeline(rows, state: .idle, firstEntry: UInt32(start * 3), earlier: start > 1 ? UInt64(start - 5) : nil)
    }

    /// The same finished session, long enough to run under the navigation
    /// bar at the default text size.
    static let tallyLong = timeline(
        [
            user("Make ties alphabetical and add a test."),
            agent((1 ... 18).map { n in
                "Paragraph \(n). The sort now compares the count first and the word second, so equal counts come out alphabetically on every run. The test covers the tie at the cut-off as well as the order before it."
            }.joined(separator: "\n\n")),
        ],
        state: .idle,
        took: [39]
    )

    static let tallyPaste = timeline([
        user((1 ... 120).map { n in
            """
            ## Phase \(n) — latency 🔎
            Review the following table and explain how to reproduce the results in the app. café → 東京.
            | widget | before | after |
            |---|---:|---:|
            | Selection | 125 ms | 12 ms |
            ```swift
            let values = (1...100).map { $0 * 2 }
            ```
            """
        }.joined(separator: "\n\n") + "\n\nCompare all 120 phases."),
    ], state: .running, since: 1)

    /// How long the tally turns worked, by the daemon's times.
    static let tallyTook: [TimeInterval?] = [8.4, 39]

    /// The tally rows up to its last work row.
    private static let tallyRows: [TimelineRow] = [
        user("What does `tally --top 5` do when words tie?"),
        work("Read 1 file and searched code 1 time", lead: .tool(.read), [
            tool("read_file(src/count.rs)", .read, facts: [.stat("64 lines")]),
            tool("grep(sort_by, src)", .search, facts: [.stat("1 match")], body: .search(lines: [
                .file(path: "src/count.rs"),
                .hit(line: 41, text: "words.sort_by(|a, b| b.1.cmp(&a.1));", matches: [TextRange(start: 6, end: 13)]),
            ])),
        ]),
        agent("They come out in whatever order the `HashMap` holding the counts iterates in, which changes from run to run: the sort compares counts alone."),
        user("Make ties alphabetical and add a test."),
        work("Read 1 file", lead: .tool(.read), [
            thought("Sorting ties", "**Sorting ties**\n\nSorting by (count desc, word asc) makes the order total, so the `HashMap`'s order stops mattering."),
            tool("read_file(src/count.rs:30-60)", .read, facts: [.stat("31 lines")], body: .code(language: "rs", text: topFn)),
        ]),
        agent("The sort now compares count (highest first), then the word:\n\n```rust\nwords.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));\n```\n\nNow the test."),
    ]

    /// The tally's last work row: two edits, then `tests`.
    private static func tallyEdits(tests: WorkStep) -> TimelineRow {
        work("Made 2 edits and ran 1 command", lead: .tool(.edit), [
            tool("str_replace(src/count.rs)", .edit, facts: [.changed(added: 1, removed: 1)], diffs: [sortDiff]),
            tool("write(tests/top.rs)", .edit, facts: [.changed(added: 24, removed: 0)], body: .code(language: "rs", text: tieTest)),
            tests,
        ])
    }

    static let topFn = """
    pub fn top(counts: &HashMap<String, usize>, n: usize) -> Vec<(&str, usize)> {
        let mut words: Vec<_> = counts.iter().map(|(w, c)| (w.as_str(), *c)).collect();
        words.sort_by(|a, b| b.1.cmp(&a.1));
        words.truncate(n);
        words
    }
    """

    static let sortDiff = FileDiff(path: "src/count.rs", patch: """
    @@ -40,3 +40,3 @@
         let mut words: Vec<_> = counts.iter().map(|(w, c)| (w.as_str(), *c)).collect();
    -    words.sort_by(|a, b| b.1.cmp(&a.1));
    +    words.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
         words.truncate(n);
    """)

    static let tieTest = """
    #[test]
    fn breaks_ties_alphabetically() {
        let counts = counts(&[("pear", 2), ("apple", 2), ("fig", 3)]);
        assert_eq!(top(&counts, 2), [("fig", 3), ("apple", 2)]);
    }
    """

    static let approval = InputPrompt(
        id: 7,
        title: "Run `cargo test -p rho-ui-core reconnect`?",
        description: nil,
        form: .choices(
            choices: [
                InputOption(id: "allow-once", label: "Allow once", kind: .accept),
                InputOption(id: "allow-session", label: "Allow for this session", kind: .other),
                InputOption(id: "deny", label: "Deny", kind: .reject),
            ],
            text: TextBox(hint: "Reason to deny (optional)", enter: "deny"),
            plan: false
        ),
        forPerson: true
    )

    /// An approval of a long command, as agents write heredocs: the title
    /// quotes it whole.
    static let longApproval = InputPrompt(
        id: 10,
        title: """
        Run `python3 - <<'EOF'
        import json, pathlib
        runs = [json.loads(line) for line in pathlib.Path("target/nextest/ci.jsonl").read_text().splitlines()]
        flaky = [r for r in runs if r["name"].endswith("redials_after_a_stall") and r["status"] == "fail"]
        print(len(flaky), "of", len(runs), "runs failed")
        for r in flaky[:5]:
            print(r["duration"], r["stdout"][-200:])
        EOF`?
        """,
        description: nil,
        form: approval.form,
        forPerson: true
    )

    /// A plan approval, as rho-ui-core makes one: an answer per mode, Keep
    /// planning, and feedback that goes with either.
    static let planApproval = InputPrompt(
        id: 8,
        title: "Carry out this plan?",
        description: """
        The test waits a fixed 5 s for the stall, but the heartbeat declares one 7 s after the last frame, so a slow runner ends the wait first.

        1. In `daemon/tests.rs`, wait on the `Stalled` event instead of the clock, with a 30 s ceiling so a real hang still fails.
        2. Drop the `sleep(5s)` and the retry loop around it.
        3. Run `cargo test -p rho-ui-core redials_after_a_stall` 50 times in a row.
        4. If any run fails, stop and report the seed and the log; otherwise run the whole `daemon` suite once.
        """,
        form: .choices(
            choices: [
                InputOption(id: "approve-auto", label: "Approve in Auto", kind: .other),
                InputOption(id: "approve-allow_edits", label: "Approve in Allow edits", kind: .other),
                InputOption(id: "keep-planning", label: "Keep planning", kind: .reject),
            ],
            text: TextBox(hint: "Feedback (optional)", enter: nil),
            plan: true
        ),
        forPerson: true
    )

    /// A secret, as rho-ui-core words one: where it goes is the
    /// description.
    static let secret = InputPrompt(
        id: 9,
        title: "Secret GITHUB_TOKEN for github",
        description: "GITHUB_TOKEN goes to the process github-mcp-server stdio",
        form: .secret(name: "GITHUB_TOKEN", reason: "To read the open issues on `rho-ui`."),
        forPerson: true
    )

    static let flakyAsking = timeline(
        [
            user("`redials_after_a_stall` fails about one run in ten on CI. Find out why and fix it."),
            work("Ran 1 command, read 2 files, and performed 1 other action", lead: .tool(.execute), [
                tool("grep(fn redials_after_a_stall, crates)", .search, facts: [.stat("1 match")]),
                tool("read_file(crates/rho-ui-core/src/daemon/tests.rs:400-470)", .read, facts: [.stat("71 lines")]),
                tool("read_file(crates/rho-ui-core/src/daemon/heartbeat.rs)", .read, facts: [.stat("212 lines")]),
                tool("git log --oneline -3 -- crates/rho-ui-core/src/daemon", .execute, body: .text(text: "4be21c0 fix(core): declare a stall 5 s after the probe\n91a7d3e feat(core): probe a quiet bridge\n0c1f8aa test(core): redial after a stall")),
            ]),
            agent("The test waits a fixed 5 s for the stall, but the heartbeat probes after 2 s of quiet and declares a stall 5 s after that, so on a slow runner the wait ends a moment before the stall. I'll wait on the `Stalled` event instead of the clock, then run the test."),
            work("Made 1 edit and ran 1 command", lead: .tool(.edit), [
                tool("str_replace(crates/rho-ui-core/src/daemon/tests.rs)", .edit, facts: [.changed(added: 3, removed: 2)]),
                tool("cargo test -p rho-ui-core reconnect", .execute, status: .pending),
            ]),
        ],
        inputs: [approval],
        state: .needsYou,
        since: 95
    )

    static let readingTime = QuestionPrompt(
        id: "place", prompt: "Where should the reading time go?", header: "Reading time", help: nil,
        choices: [
            QuestionOption(value: "under", label: "Under the title", description: "On its own line, in the muted color."),
            QuestionOption(value: "date", label: "After the date", description: "“Dec 6 · 4 min read”"),
            QuestionOption(value: "none", label: "Only on the post page", description: nil),
        ],
        multiple: false, takesText: true, required: true, suggested: ["date"]
    )

    static let blogQuestions = InputPrompt(id: 3, title: "Questions for you", description: nil, form: .questions(reason: nil, questions: [readingTime]), forPerson: true)

    static let blogAsking = timeline(
        [
            user("Add estimated reading time to post titles."),
            work("Searched code 1 time", lead: .tool(.search), [
                tool("glob(templates/*.html)", .search, facts: [.stat("3 files")], body: .search(lines: [
                    .file(path: "templates/base.html"), .file(path: "templates/index.html"), .file(path: "templates/post.html"),
                ])),
            ]),
            agent("Reading time is words / 220, rounded up. Before I change the templates, one question."),
        ],
        inputs: [blogQuestions],
        state: .needsYou,
        since: 40
    )

    static let toolQuestions = [
        QuestionPrompt(
            id: "language", prompt: "Which language should the tool use?", header: "Set up the tool", help: nil,
            choices: [
                QuestionOption(value: "rust", label: "Rust", description: "What the rest of the repo is written in, so it shares the lints, the build and the release."),
                QuestionOption(value: "go", label: "Go", description: "Quicker to build."),
            ],
            multiple: false, takesText: true, required: true, suggested: ["rust"]
        ),
        QuestionPrompt(
            id: "checks", prompt: "Which checks should CI run?", header: nil, help: "Each runs on every push.",
            choices: [
                QuestionOption(value: "fmt", label: "Format", description: nil),
                QuestionOption(value: "clippy", label: "Lints", description: nil),
                QuestionOption(value: "test", label: "Tests", description: nil),
                QuestionOption(value: "docs", label: "Docs build", description: nil),
            ],
            multiple: true, takesText: false, required: false, suggested: ["fmt", "clippy", "test"]
        ),
    ]

    static let toolQuestionsInput = InputPrompt(id: 1, title: "Questions for you", description: nil, form: .questions(reason: nil, questions: toolQuestions), forPerson: true)

    static let toolAsking = timeline(
        [
            user("Set up the new tool: a CLI that reads our logs and prints the slowest requests."),
            agent("Two things to settle before I scaffold it."),
        ],
        inputs: [toolQuestionsInput],
        state: .needsYou,
        since: 12
    )

    /// The Ship lead, after its orchestrator reported that it needs a
    /// decision: the report's card, the turn rho began to read it, and the
    /// lead's reply.
    static let shipReported = timeline(
        [
            user("Wire the phone's screens to the core, and take each PR to green."),
            work("Started 1 session", lead: .sessions, [tool("sessions(new · Wire the iPhone screens to the core)", .other)]),
            agent("The orchestrator is on it. I'll pick it up when it reports."),
            card("Needs a decision · Wire the iPhone screens to the core", .notable, .warning, detail: shipReport),
            wake,
            agent("The orchestrator asks whether **#12** merges before the signing PR. I'd take #12 first: the signing PR rebases onto it cleanly."),
        ],
        state: .idle,
        took: [12, 6]
    )

    /// The orchestrator's report, as it wrote it.
    static let shipReport = """
    Both new PRs are queued and their workers have started; nothing needs a reorder.

    **Where it stands:** #12 passed its hand-back list and 4 review rounds. It now has the build slot to rebase onto `main` and re-run its checks.

    **Order:** #12 → signing → the leads list → images.

    - Merge #12 first? Its rebase is clean.
    - Or hold it for the signing PR, which touches the same project file.
    """

    /// The parser subagent's session while its run writes it: its prompt
    /// and the file it is reading. `writer` says who writes it, as the
    /// core's `Composing` does once it observes the session.
    static func subagentTimeline(
        writer: SessionWriter,
        ended: Bool,
        model: String? = "Huge",
        reasoning: String? = "High"
    ) -> LoadedTimeline {
        let reading = tool(
            "read_file(src/parser.rs)",
            .read,
            status: ended ? .done : .running,
            facts: [.stat("212 lines")]
        )
        var rows: [TimelineRow] = [
            user("Read the parser"),
            work("Read 1 file", lead: .tool(.read), [reading]),
        ]
        if ended { rows.append(agent("Found the parser.")) }
        var timeline = timeline(rows, state: ended ? .idle : .running, since: ended ? nil : 12, took: ended ? [21] : [])
        timeline.composing = Composing(
            writer: writer,
            agent: "worker",
            model: model,
            reasoning: reasoning,
            context: ContextUse(used: 52_000, size: 200_000)
        )
        return timeline
    }

    static let subagentRunning = subagentTimeline(writer: .run(continuable: true, kept: false), ended: false)
    static let subagentKept = subagentTimeline(writer: .run(continuable: true, kept: true), ended: false)
    static let subagentEnded = subagentTimeline(writer: .ended(continuable: true), ended: true)
    static let subagentEndedNonRho = subagentTimeline(
        writer: .ended(continuable: false),
        ended: true,
        model: "Claude Sonnet 4.5",
        reasoning: nil
    )
    /// Its row, which the session screen reads for its title. A subagent
    /// has no line in the session list itself.
    static let subagentRow = row(subagent, ["rho-ui"], "Read the parser", .working, ago: 4)

    /// Messages the person didn't write, beside one of their own: another
    /// session's titled and untitled prompts, rho's three kinds, and an
    /// unnamed sender's. The titled session's carries an image, shown when
    /// its row opens.
    static let messageOrigins = timeline(
        [
            user("Check the release train before lunch."),
            user(
                "**Merge #12 next**, then tell the release lead.\n\nThe whole note stays available under the row, with its screenshot.",
                images: [held(screenshot)],
                origin: .session(id: shipLead.id, on: nil, title: "Ship the release")
            ),
            user(
                "## Rebase the signing PR\n\nOnce #12 lands, rebase the signing branch onto it.",
                origin: .session(id: "8f4a2c91d7", on: nil, title: nil)
            ),
            user("Go on from the turn the restart cut short.", origin: .rho(.restart)),
            user("The signing pull request merged while the session was away.", origin: .rho(.notification)),
            user("A note rho wrote for the session.", origin: .rho(.other)),
            user("- Read the release checklist first\n- Then pick the next train", origin: .other),
        ],
        state: .idle
    )

    static let longMessage = timeline(
        [
            user(
                String(repeating: "Compare the latest build with the reference images and note any changes to the release checklist. ", count: 10)
                    + "Send the final report before lunch.",
                images: [held(screenshot), held(icon, index: 1)],
                origin: .session(id: shipLead.id, on: nil, title: "Review the mobile release candidate build")
            ),
            user("The build is ready.", origin: .session(id: shipLead.id, on: nil, title: "Ship the release")),
            user("The build finished.", origin: .rho(.notification)),
        ],
        state: .idle
    )

    /// The titled session's message in `messageOrigins`, open.
    static let messageOriginOpen: Folds = {
        let entry = messageOrigins.rows.compactMap { row -> UInt32? in
            guard case let .user(entry, _, _, origin?) = row, case .session = origin else { return nil }
            return entry
        }.first
        guard let entry else { preconditionFailure("messageOrigins has a session's message") }
        return Folds(open: [.message(entry)])
    }()

    static let timelines: [SessionKey: LoadedTimeline] = [
        shipLead: shipReported,
        tally: tallyRunning,
        flaky: flakyAsking,
        blog: blogAsking,
        tool: toolAsking,
    ]

    static func devices() -> [String: DeviceList] {
        let day: Int64 = 86_400
        return [workstation: DeviceList(devices: [
            PairedDevice(name: "iPhone", platform: "ios", pairedAt: t - day * 3, lastSeen: t, connected: true, thisDevice: true, push: nil),
            PairedDevice(name: "macbook", platform: "macos", pairedAt: t - day * 40, lastSeen: t - 120, connected: true, thisDevice: false, push: nil),
            PairedDevice(name: "old-ipad", platform: "ipados", pairedAt: t - day * 90, lastSeen: t - day * 12, connected: false, thisDevice: false, push: nil),
            // A token `rho daemon bridge setup` made, by a rho before pairing dates.
            PairedDevice(name: "rho-ui", platform: nil, pairedAt: nil, lastSeen: nil, connected: false, thisDevice: false, push: nil),
        ])]
    }

    static func pairing() -> PairingCode {
        PairingCode(
            pairing: "rho_pair_2_eyJ1cmwiOiJ3c3M6Ly93b3Jrc3RhdGlvbi50YWlsMTIzNC50cy5uZXQvd3MiLCJjb2RlIjoiN2ZRMnhLOWJMcVoxVjNtTnI4VHdBQSIsIm5hbWUiOiJ3b3Jrc3RhdGlvbiJ9",
            expiresAt: t + 598
        )
    }

    /// The store with everything in it. An empty `startChoices` makes a
    /// folder read fail, as an unreachable machine does.
    @MainActor static func store(
        choices: [String: StartChoices] = [workstation: startChoices, devbox: startChoices]
    ) -> Store {
        Store(
            machines: machines,
            list: list(),
            timelines: timelines,
            devices: devices(),
            agents: agents(),
            pushCenter: PushCenter(),
            startChoices: choices,
            folders: [workstation: folders, devbox: folders],
            clock: now,
            pictures: Pictures { try picture($0) }
        )
    }
}

// MARK: Building timelines

extension Fixtures {
    /// How a fixture's turn stands: the core's `TurnState`, whose running
    /// turn `timeline` works out.
    enum Turning {
        case idle, running, needsYou
    }

    /// A timeline of `rows`, numbered as the daemon's entries would be,
    /// with the turns rho-ui-core's `Timeline` finds in them: a turn from
    /// each prompt, whose working runs through its last work row, and which
    /// took as long as `took` says, by turn. `since` is how many seconds
    /// ago the running turn began, and `delay` what holds it up.
    static func timeline(
        _ rows: [TimelineRow], inputs: [InputPrompt] = [], state turning: Turning, since: Int64? = nil,
        delay: TurnDelay? = nil, took: [TimeInterval?] = [], firstEntry: UInt32 = 0, earlier: UInt64? = nil,
        botChat: BotChat? = nil
    ) -> LoadedTimeline {
        let rows = numbered(rows, from: firstEntry)
        // A prompt opens a turn, and so does a wake.
        let prompts = rows.indices.filter {
            switch rows[$0] {
            case .user, .wake: true
            default: false
            }
        }
        let turns = prompts.enumerated().map { n, prompt in
            let end = n + 1 < prompts.count ? prompts[n + 1] : rows.count
            let lastWork = (prompt + 1 ..< end).last { if case .work = rows[$0] { true } else { false } }
            let pinned = (prompt + 1 ..< (lastWork ?? prompt) + 1).filter {
                switch rows[$0] {
                case .compaction, .handoff, .surface: true
                default: false
                }
            }
            return Turn(
                rows: RowSpan(start: UInt32(prompt), end: UInt32(end)),
                working: lastWork.map { RowSpan(start: UInt32(prompt + 1), end: UInt32($0 + 1)) },
                pinned: pinned.map(UInt32.init),
                took: n < took.count ? took[n] : nil
            )
        }
        let runs = turning != .idle
        precondition(runs == (since != nil) && (!runs || !turns.isEmpty), "a running turn, and only one, has a start")
        let running = since.map {
            RunningTurn(index: UInt32(turns.count - 1), since: Date(timeIntervalSince1970: TimeInterval(t - $0)), delay: delay)
        }
        let state: TurnState = switch (turning, running) {
        case let (.running, turn?): .running(turn: turn)
        case let (.needsYou, turn?): .needsYou(turn: turn)
        default: .idle
        }
        let composing = Composing(writer: .person, agent: nil, model: nil, reasoning: nil, context: nil)
        return LoadedTimeline(SessionTimeline(
            rows: rows, turns: turns, inputs: inputs, state: state, composing: composing, earlier: earlier,
            botChat: botChat
        ))
    }

    /// `rows` with the entries they would start at: one per message, and
    /// one per step of a work row.
    private static func numbered(_ rows: [TimelineRow], from first: UInt32) -> [TimelineRow] {
        var next = first
        func take() -> UInt32 {
            defer { next += 1 }
            return next
        }
        return rows.map { row in
            switch row {
            case let .user(_, text, images, origin):
                let entry = take()
                return .user(entry: entry, text: text, images: images.map { $0.held(by: entry) }, origin: origin)
            case let .agent(_, text):
                return .agent(entry: take(), text: text)
            case var .work(work):
                work.entry = next
                work.steps = work.steps.map { step in
                    switch step {
                    case let .thought(_, line, text):
                        return .thought(entry: take(), line: line, text: text)
                    case var .tool(tool):
                        tool.entry = take()
                        tool.images = tool.images.map { $0.held(by: tool.entry) }
                        return .tool(tool)
                    }
                }
                return .work(work)
            case let .notice(_, lines, detail):
                return .notice(entry: take(), lines: lines, detail: detail)
            case let .wake(_, returned, explained):
                return .wake(entry: take(), returned: returned, explained: explained)
            case let .compaction(_, before, after):
                return .compaction(entry: take(), before: before, after: after)
            case var .handoff(handoff):
                handoff.entry = take()
                return .handoff(handoff)
            case let .surface(_, surface, call):
                return .surface(entry: take(), surface: surface, call: call)
            case .child:
                preconditionFailure("the fixtures write no children's cards")
            }
        }
    }

    /// A prompt, with the images attached to it, numbered by `timeline`.
    static func user(_ text: String, images: [ImageRef] = [], origin: Origin? = nil) -> TimelineRow {
        .user(entry: 0, text: text, images: images, origin: origin)
    }

    /// A reply, numbered by `timeline`.
    static func agent(_ text: String) -> TimelineRow { .agent(entry: 0, text: text) }

    /// A card rho sent: one event, and its body.
    static func card(
        _ text: String, _ urgency: Urgency, _ tone: NoticeTone, detail: String?, isProcess: Bool = false
    ) -> TimelineRow {
        let line = NoticeLine(text: text, urgency: urgency, tone: tone, isProcess: isProcess)
        return .notice(entry: 0, lines: [line], detail: detail)
    }

    /// A turn rho began of its own, as a card above says why.
    static let wake = TimelineRow.wake(entry: 0, returned: 0, explained: true)

    /// A thought, its line and its whole text.
    static func thought(_ line: String, _ text: String) -> WorkStep { .thought(entry: 0, line: line, text: text) }

    /// A work row, with the summary rho-ui-core's `summary` writes for
    /// `steps`, and its `worst_ending`.
    static func work(_ summary: String, lead: Lead?, _ steps: [WorkStep]) -> TimelineRow {
        let statuses = steps.compactMap { if case let .tool(tool) = $0 { tool.status } else { nil } }
        let worst: BadEnding? = statuses.contains(.failed) ? .failed : statuses.contains(.cancelled) ? .cancelled : nil
        return .work(WorkRow(entry: 0, steps: steps, summary: Summary(text: summary, lead: lead), worstEnding: worst))
    }

    /// A tool call; a command's line cuts its label, so its details hold
    /// the whole of it. It opens to anything it has, as rho-ui-core's
    /// `has_details` says.
    static func tool(
        _ label: String, _ kind: ToolKind, status: ToolState = .done, facts: [ToolFact] = [],
        body: ToolBody = .none, diffs: [FileDiff] = [], images: [ImageRef] = []
    ) -> WorkStep {
        let title = kind == .execute ? label : nil
        let notes = facts.contains { fact in
            switch fact {
            case .note, .error: true
            case .changed, .stat: false
            }
        }
        return .tool(ToolStep(
            entry: 0, line: label, title: title, lead: .tool(kind), status: status, facts: facts, body: body,
            diffs: diffs, images: images, deferred: [],
            hasDetails: body != ToolBody.none || !diffs.isEmpty || title != nil || notes || !images.isEmpty
        ))
    }
}

private extension ImageRef {
    /// The same image, held by entry `entry`.
    func held(by entry: UInt32) -> ImageRef {
        switch self {
        case let .held(_, index, bytes, hash): .held(entry: entry, index: index, bytes: bytes, hash: hash)
        case .file, .surface: self
        }
    }
}
#endif
