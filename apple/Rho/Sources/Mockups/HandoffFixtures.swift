#if DEBUG
import RhoMobileCore

/// Sessions handed off to another model, or compacted.
extension Fixtures {
    static let opus = HandoffModel(name: "Claude Opus 5.5", logo: "anthropic")
    static let sonnet = HandoffModel(name: "Claude Sonnet 5", logo: "anthropic")
    static let gpt = HandoffModel(name: "GPT-5.5", logo: "openai")
    /// From a provider the person added, which has no logo.
    static let custom = HandoffModel(name: "qwen3-coder-local", logo: nil)
    static let longName = HandoffModel(name: "Gemini 3.1 Pro Preview (Extended Thinking, 2M context)", logo: "gemini")

    static func handedOff(_ mode: HandoffMode? = nil) -> HandoffStage {
        .done(before: 247_300, after: 54_100, mode: mode)
    }

    static func handoff(from: HandoffModel?, to: HandoffModel, _ stage: HandoffStage) -> TimelineRow {
        .handoff(HandoffRow(entry: 0, from: from, to: to, stage: stage))
    }

    /// A finished turn, then `row`.
    static func afterATurn(_ row: TimelineRow) -> LoadedTimeline {
        timeline([
            user("Make ties alphabetical and add a test."),
            work("Read 1 file", lead: .tool(.read), [tool("read_file(src/count.rs)", .read)]),
            agent("Words with the same count now come out in alphabetical order. All 7 tests pass."),
            row,
        ], state: .idle, took: [39])
    }

    /// A finished, folded turn that compacted and handed off as it worked.
    static let handedOffMidTurn = timeline([
        user("Make ties alphabetical and add a test."),
        work("Read 1 file", lead: .tool(.read), [tool("read_file(src/count.rs)", .read)]),
        .compaction(entry: 0, before: 84, after: 12),
        handoff(from: opus, to: gpt, handedOff()),
        work("Made 1 edit", lead: .tool(.edit), [tool("str_replace(src/count.rs)", .edit)]),
        agent("Words with the same count now come out in alphabetical order. All 7 tests pass."),
    ], state: .idle, took: [39])
}
#endif
