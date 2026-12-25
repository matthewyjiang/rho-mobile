#if DEBUG
import RhoMobileCore

/// What a `ui` call shows, as the core reads it.
extension Fixtures {
    /// A turn that waits on its form.
    static let surfaceAsked = timeline([
        user("Deploy the API."),
        work("Read 1 file", lead: .tool(.read), [tool("read_file(deploy.toml)", .read)]),
        .surface(entry: 0, surface: deployForm.id, call: "call-1"),
    ], state: .running, since: 12)

    /// A finished turn that showed one.
    static let surfaceShown = timeline([
        user("Show me the build."),
        work("Read 1 file", lead: .tool(.read), [tool("read_file(build.log)", .read)]),
        .surface(entry: 0, surface: deployForm.id, call: "call-1"),
        agent("The p99 is back under two seconds."),
    ], state: .idle, took: [9])

    /// A form partly filled in: its name is missing, which its field and
    /// not its Deploy button says.
    static let deployForm = surface(card([
        text("### Deploy a service"),
        caption("Production deploys page whoever is on call."),
        field("Service", "", placeholder: "api", failures: [SurfaceFailure(message: "Name the service to deploy", blocks: true)]),
        .choices(input: input("Environment"), options: options(["Staging", "Production"], on: [0]), style: .radios),
        .checkBox(input: input("Notify the channel"), checked: true),
        .slider(input: input("Replicas"), value: 3, min: 1, max: 10, step: 1),
        buttons([button("Cancel"), button("Deploy", .primary, enabled: false)]),
    ]))

    /// The same, filled in but for a number that isn't one.
    static let deployInvalid = surface(card([
        text("### Deploy a service"),
        field("Service", "api"),
        field("Timeout (s)", "3x", .number, failures: [SurfaceFailure(message: "Enter a number", blocks: true)]),
        field("Release notes", "Ties sort alphabetically.\nThe redial no longer waits out the stall.", .long),
        buttons([button("Cancel"), button("Deploy", .primary, enabled: false)]),
    ]))

    /// The same once the session no longer has it.
    static let deployClosed = surface(card([
        text("### Deploy a service"),
        field("Service", "api", editable: false),
        .choices(input: input("Environment", editable: false), options: options(["Staging", "Production"], on: [1]), style: .radios),
        buttons([button("Cancel", enabled: false), button("Deploy", .primary, enabled: false)]),
    ]), stale: "the session has no surface deploy")

    /// The other inputs, two of them side by side.
    static let everyInput = surface(card([
        .row(children: [
            SurfaceChild(node: field("First name", "Ada"), width: .fills(share: 1, moment: false)),
            SurfaceChild(node: field("Last name", "Lovelace"), width: .fills(share: 1, moment: false)),
        ], justify: .start, align: .stretch),
        .row(children: [
            SurfaceChild(node: .column(children: [caption("From"), field("", "main")], align: .stretch), width: .fills(share: 1, moment: false)),
            SurfaceChild(node: .column(children: [caption("To"), field("", "")], align: .stretch), width: .fills(share: 1, moment: false)),
        ], justify: .start, align: .stretch),
        field("Token", "hunter2", .obscured),
        .moment(input: input("Not before"), kind: .dateTime, value: SurfaceMoment(year: 2027, month: 1, day: 31, hour: 9, minute: 30)),
        .row(children: ["From", "To"].map { label in
            SurfaceChild(node: .column(children: [
                .moment(input: input(label), kind: .dateTime, value: SurfaceMoment(year: 2027, month: 2, day: 1, hour: 18, minute: 0)),
            ], align: .stretch), width: .fills(share: 1, moment: true))
        }, justify: .start, align: .stretch),
        .moment(input: input("Remind me"), kind: .date, value: nil),
        .choices(input: input("Checks"), options: options(["Format", "Lints", "Tests"], on: [0, 2]), style: .checkboxes),
        .choices(input: input("Languages"), options: options(["Rust", "Swift", "Kotlin", "Go", "TypeScript"], on: [0, 1]), style: .chips),
        .slider(input: input("Coverage"), value: 82.5, min: 0, max: 100, step: 0.5),
    ]))

    /// What shows rather than asks: tabs, pictures, media, icons, and what
    /// a component this app can't draw leaves.
    static let buildReport = surface(.column(children: [
        text("### Build 413"),
        .tabs(target: target("tabs"), titles: ["Summary", "Log"], selected: 0, body: .column(children: [
            .picture(image: .surface(surface: "deploy", hash: 1), description: "Latency by build", fit: .contain, size: .mediumFeature),
            .row(children: [icon("check"), own(text("Tests")), upright, icon("warning"), own(text("Docs")), own(caption("2 warnings"))], justify: .start, align: .center),
            .divider(vertical: false),
            .media(kind: .video, name: "Demo", link: "https://example.com/demo.mp4"),
            .media(kind: .audio, name: "standup.mp3", link: nil),
            .placeholder(text: "[Chart]"),
        ], align: .stretch)),
        buttons([
            .modal(label: SurfaceLabel(text: "Details", icon: "info"), accessibleName: "Details", content: text("Built from `main` in 41 s.")),
            button("Open the run", .borderless),
        ]),
    ], align: .stretch), refused: ["no component Chart in the catalog."])

    private static func surface(_ root: SurfaceNode, stale: String? = nil, refused: [String] = []) -> Surface {
        Surface(id: "deploy", revision: 1, call: "call-1", root: root, stale: stale, refused: refused)
    }

    private static func target(_ component: String) -> SurfaceTarget { SurfaceTarget(component: component, item: nil) }

    private static func card(_ children: [SurfaceNode]) -> SurfaceNode {
        .card(child: .column(children: children, align: .stretch))
    }

    private static func text(_ text: String) -> SurfaceNode { .text(text: text, caption: false) }

    private static func caption(_ text: String) -> SurfaceNode { .text(text: text, caption: true) }

    private static func own(_ node: SurfaceNode) -> SurfaceChild { SurfaceChild(node: node, width: .own) }

    private static func icon(_ name: String) -> SurfaceChild { own(.icon(name: name)) }

    private static let upright = own(.divider(vertical: true))

    private static func input(_ label: String, editable: Bool = true, failures: [SurfaceFailure] = []) -> SurfaceInput {
        SurfaceInput(target: target(label), label: label, accessibleName: label, editable: editable, failures: failures)
    }

    private static func field(
        _ label: String, _ value: String, _ kind: SurfaceFieldKind = .short, placeholder: String = "",
        editable: Bool = true, failures: [SurfaceFailure] = []
    ) -> SurfaceNode {
        .field(SurfaceField(
            input: input(label, editable: editable, failures: failures), kind: kind, value: value, placeholder: placeholder
        ))
    }

    private static func options(_ labels: [String], on: Set<Int>) -> [SurfaceOption] {
        labels.enumerated().map { SurfaceOption(label: $1, selected: on.contains($0)) }
    }

    private static func button(_ label: String, _ variant: ButtonVariant = .default, enabled: Bool = true) -> SurfaceNode {
        .button(SurfaceButton(
            target: target(label), label: SurfaceLabel(text: label, icon: nil), accessibleName: label,
            variant: variant, enabled: enabled, sends: true, failures: []
        ))
    }

    private static func buttons(_ buttons: [SurfaceNode]) -> SurfaceNode {
        .row(children: buttons.map(own), justify: .end, align: .center)
    }
}
#endif
