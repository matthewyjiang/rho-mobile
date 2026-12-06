#if DEBUG
import Foundation
import RhoMobileCore

/// The data the mockups show: what `Client` events would leave in the
/// store, written by hand.
enum Fixtures {
    static let workstation = "workstation"
    static let devbox = "devbox"

    static let machines = [
        MachineSummary(id: workstation, label: "workstation", address: "wss://workstation.tail1234.ts.net/ws", state: .connected, canPush: true, pushOn: true),
        MachineSummary(id: devbox, label: "devbox", address: "ws://100.75.54.239:8767/ws", state: .connected, canPush: true),
    ]

    static let flaky = SessionKey(machine: workstation, id: "s-flaky")
    static let blog = SessionKey(machine: devbox, id: "s-blog")
    static let tally = SessionKey(machine: workstation, id: "s-tally")
    static let tool = SessionKey(machine: workstation, id: "s-tool")

    static func rows(now: Date) -> [SessionRow] {
        let t = Int64(now.timeIntervalSince1970)
        func row(_ key: SessionKey, _ cwd: String, _ title: String?, _ activity: Activity, ago minutes: Int64) -> SessionRow {
            SessionRow(machine: key.machine, id: key.id, title: title, cwd: cwd, activity: activity, updated: t - minutes * 60)
        }
        return [
            row(flaky, "/home/mjiang/rho-ui", "Fix the flaky reconnect test", .needsYou, ago: 1),
            row(blog, "/home/m/blog", "Add estimated reading time to post titles", .needsYou, ago: 4),
            row(tally, "/home/mjiang/tally", "Sort tally ties alphabetically and add a test", .working, ago: 0),
            row(SessionKey(machine: workstation, id: "s-list"), "/home/mjiang/rho-ui", "Move the session list model into rho-ui-core", .working, ago: 2),
            row(SessionKey(machine: devbox, id: "s-waitfor"), "/home/m/waitfor", "Clarify and simplify parse_duration parsing", .idle, ago: 33),
            row(SessionKey(machine: workstation, id: "s-csv"), "/home/mjiang/csvpeek", "Add --columns option to csvpeek", .idle, ago: 34),
            row(SessionKey(machine: devbox, id: "s-dot"), "/home/m/dotfiles", "Add git branch to tmux status bar", .idle, ago: 48),
            row(tool, "/home/mjiang/tool", "Set up the new tool", .needsYou, ago: 6),
            row(SessionKey(machine: workstation, id: "s-mobile"), "/home/mjiang/rho-mobile", "Mock the iPhone screens", .idle, ago: 130),
            row(SessionKey(machine: workstation, id: "s-new"), "/home/mjiang/tally", nil, .idle, ago: 60 * 26),
        ]
        .sorted { ($0.activity.rank, -$0.updated) < ($1.activity.rank, -$1.updated) }
    }

    // MARK: Transcripts

    static let tallyRunning = Transcript(
        entries: [
            .user(text: "Words with the same count come out in a different order on every run of `tally --top 5 notes.md`. Make ties alphabetical and add a test."),
            .thought(text: "The counts live in a HashMap, so iteration order changes per run. Sorting by (count desc, word asc) fixes it."),
            .tool(line: "rg -n \"sort_by\" src", status: .done, output: "src/count.rs:41:    words.sort_by(|a, b| b.1.cmp(&a.1));"),
            .tool(line: "sed -n 30,60p src/count.rs", status: .done, output: "pub fn top(counts: &HashMap<String, usize>, n: usize) -> Vec<(&str, usize)> {\n    let mut words: Vec<_> = counts.iter().map(|(w, c)| (w.as_str(), *c)).collect();\n    words.sort_by(|a, b| b.1.cmp(&a.1));\n    words.truncate(n);\n    words\n}"),
            .agent(text: "The fix is in `Tally::top` in `count.rs`. The order was changing because the counts live in a `HashMap`, whose iteration order changes from run to run, and the old sort only compared counts. The sort now compares count (highest first), then the word:\n\n```rust\nwords.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));\n```\n\nNow the test."),
            .tool(line: "apply_patch src/count.rs tests/top.rs", status: .done, output: "M src/count.rs\nA tests/top.rs"),
            .tool(line: "cargo test -p tally", status: .running, output: "   Compiling tally v0.3.1\n    Finished test profile in 2.31s\n     Running tests/top.rs"),
        ],
        inputs: [],
        state: .running
    )

    static let tallyDone = Transcript(
        entries: Array(tallyRunning.entries.dropLast()) + [
            .tool(line: "cargo test -p tally", status: .done, output: "test breaks_ties_alphabetically ... ok\ntest result: ok. 7 passed; 0 failed"),
            .agent(text: "Words with the same count now come out in alphabetical order, so `tally --top 5 notes.md` prints the same thing every run. I ran it three times and got identical output each time.\n\n**The test** is `breaks_ties_alphabetically`. It checks a list with several ties, and also that when the `--top N` cut-off falls inside a tie, the alphabetically first words are the ones kept. All 7 tests pass."),
        ],
        inputs: [],
        state: .idle
    )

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
            textHint: "Reason to deny (optional)"
        ),
        forPerson: true
    )

    static let flakyAsking = Transcript(
        entries: [
            .user(text: "`redials_after_a_stall` fails about one run in ten on CI. Find out why and fix it."),
            .tool(line: "rg -n \"fn redials_after_a_stall\" crates", status: .done, output: "crates/rho-ui-core/src/daemon/tests.rs:412:async fn redials_after_a_stall() {"),
            .tool(line: "sed -n 400,470p crates/rho-ui-core/src/daemon/tests.rs", status: .done, output: "…"),
            .agent(text: "The test waits a fixed 5 s for the stall, but the heartbeat probes after 2 s of quiet and declares a stall 5 s after that, so on a slow runner the wait ends a moment before the stall. I'll wait on the `Stalled` event instead of the clock, then run the test 50 times."),
            .tool(line: "apply_patch crates/rho-ui-core/src/daemon/tests.rs", status: .done, output: "M crates/rho-ui-core/src/daemon/tests.rs"),
            .tool(line: "cargo test -p rho-ui-core reconnect", status: .pending, output: ""),
        ],
        inputs: [approval],
        state: .needsYou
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

    static let blogAsking = Transcript(
        entries: [
            .user(text: "Add estimated reading time to post titles."),
            .tool(line: "ls templates", status: .done, output: "base.html\nindex.html\npost.html"),
            .agent(text: "Reading time is words / 220, rounded up. Before I change the templates, one question."),
        ],
        inputs: [blogQuestions],
        state: .needsYou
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
            id: "checks", prompt: "Which checks should CI run?", header: nil, help: nil,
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

    static let toolAsking = Transcript(
        entries: [
            .user(text: "Set up the new tool: a CLI that reads our logs and prints the slowest requests."),
            .agent(text: "Two things to settle before I scaffold it."),
        ],
        inputs: [toolQuestionsInput],
        state: .needsYou
    )

    static let transcripts: [SessionKey: Transcript] = [
        tally: tallyRunning,
        flaky: flakyAsking,
        blog: blogAsking,
        tool: toolAsking,
    ]

    static func devices(now: Date) -> [String: [PairedDevice]] {
        let t = Int64(now.timeIntervalSince1970)
        return [workstation: [
            PairedDevice(name: "iPhone", platform: "ios", lastSeen: t, connected: true, isThisDevice: true),
            PairedDevice(name: "macbook", platform: "macos", lastSeen: t - 120, connected: true, isThisDevice: false),
            PairedDevice(name: "old-ipad", platform: "ipados", lastSeen: t - 86_400 * 12, connected: false, isThisDevice: false),
        ]]
    }

    static func pairing(now: Date) -> PairingCode {
        PairingCode(
            pairing: "rho_pair_2_eyJ1cmwiOiJ3c3M6Ly93b3Jrc3RhdGlvbi50YWlsMTIzNC50cy5uZXQvd3MiLCJjb2RlIjoiN2ZRMnhLOWJMcVoxVjNtTnI4VHdBQSIsIm5hbWUiOiJ3b3Jrc3RhdGlvbiJ9",
            expiresAt: Int64(now.timeIntervalSince1970) + 598
        )
    }

    /// The store with everything in it.
    @MainActor static func store(now: Date) -> Store {
        Store(
            machines: machines,
            rows: rows(now: now),
            transcripts: transcripts,
            devices: devices(now: now),
            pairings: [workstation: pairing(now: now)],
            now: now
        )
    }
}

private extension Activity {
    /// The core's order (`session_list::rank`).
    var rank: Int {
        switch self {
        case .needsYou: 0
        case .working: 1
        case .idle: 2
        }
    }
}
#endif
