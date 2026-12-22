import RhoMobileCore
import SwiftUI

/// A context handoff, between two rules as a compaction is, in the
/// desktop's words (rho-ui's `transcript/handoff.rs`), with each model's
/// provider logo before its name. On one line where it fits, else what it
/// did over the models it moved between.
struct HandoffRowView: View {
    let row: HandoffRow
    @ScaledLayout(relativeTo: .footnote) private var layout

    var body: some View {
        Divided(style: isFailed ? AnyShapeStyle(Color.rhoWarning) : AnyShapeStyle(.secondary)) {
            VStack(spacing: layout[Space.part]) {
                switch row.stage {
                case .running:
                    moved("Handing off")
                case let .done(before, after, mode):
                    moved("Handed off")
                    Text("\(tokensText(count: before)) → \(tokensText(count: after)) tokens")
                    if let mode {
                        Label(mode.text, systemImage: "shield")
                    }
                case let .failed(reason, kept):
                    failed(reason, kept: kept)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }

    private var isFailed: Bool {
        if case .failed = row.stage { true } else { false }
    }

    private func moved(_ what: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: layout[Space.compact]) {
                mark
                Text("\(what) ·")
                fromModel
                toModel
            }
            VStack(spacing: layout[Space.part]) {
                HStack(spacing: layout[Space.compact]) {
                    mark
                    Text(what)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: layout[Space.compact]) {
                        fromModel
                        toModel
                    }
                    VStack(spacing: layout[Space.part]) {
                        fromModel
                        toModel
                    }
                }
            }
        }
    }

    @ViewBuilder private var fromModel: some View {
        if let from = row.from { ModelName(model: from) }
    }

    /// The model it moves to, after an arrow when it moves from another.
    private var toModel: some View {
        HStack(spacing: layout[Space.compact]) {
            if row.from != nil { Text("→") }
            ModelName(model: row.to)
        }
    }

    @ViewBuilder private func failed(_ reason: String, kept: HandoffModel) -> some View {
        let name = HandoffModel(name: "\(row.to.name):", logo: row.to.logo)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: layout[Space.compact]) {
                mark
                Text("Couldn't hand off to")
                ModelName(model: name)
            }
            VStack(spacing: layout[Space.part]) {
                HStack(spacing: layout[Space.compact]) {
                    mark
                    Text("Couldn't hand off to")
                }
                ModelName(model: name)
            }
        }
        Text(reason)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: layout[Space.compact]) {
                Text("Still on")
                ModelName(model: kept)
            }
            VStack(spacing: layout[Space.part]) {
                Text("Still on")
                ModelName(model: kept)
            }
        }
    }

    @ViewBuilder private var mark: some View {
        switch row.stage {
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "arrow.left.arrow.right")
        case .failed: Image(systemName: "exclamationmark.triangle")
        }
    }
}

/// A model's name after its provider's logo.
private struct ModelName: View {
    let model: HandoffModel
    @ScaledLayout(relativeTo: .footnote) private var layout

    var body: some View {
        HStack(spacing: layout[Space.part]) {
            logo
                .resizable()
                .scaledToFit()
                .frame(width: layout[TranscriptLayout.modelLogo], height: layout[TranscriptLayout.modelLogo])
            Text(model.name)
        }
    }

    /// From Logos.xcassets, in the text's color; the desktop's server for a
    /// custom or unknown provider.
    private var logo: Image {
        model.logo.map { Image("Logos/\($0)") } ?? Image(systemName: "server.rack")
    }
}

extension HandoffMode {
    var text: String { "\(from) → \(to)\(why)" }

    var spoken: String { "Permission mode \(from) to \(to)\(why)" }

    private var why: String {
        runtime.map { ": \($0) can't run \(from)" } ?? ""
    }
}

extension HandoffRow {
    /// What VoiceOver says of it, without the arrows and logos.
    var spoken: String {
        let move = from.map { "from \($0.name) to \(to.name)" } ?? "to \(to.name)"
        switch stage {
        case .running:
            return "Handing off \(move)"
        case let .done(before, after, mode):
            let sizes = "\(tokensText(count: before)) to \(tokensText(count: after)) tokens"
            return ["Handed off \(move)", sizes, mode?.spoken].compactMap(\.self).joined(separator: ", ")
        case let .failed(reason, kept):
            return "Couldn't hand off to \(to.name): \(reason), still on \(kept.name)"
        }
    }
}
