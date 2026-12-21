import RhoMobileCore
import SwiftUI

// rho-ui's palette (crates/rho-ui/themes/rho-ui.json), for the few places
// the phone colors something itself: everything else is the platform's own.
extension Color {
    /// The desktop's selection and active-row blue, the app's tint.
    static let rhoAccent = Color(light: 0x4A6FD0, dark: 0x6B8FE0)
    /// Status colors keep small text legible on plain and grouped rows.
    static let rhoWarning = Color(light: 0x924909, dark: 0xFFBB73)
    static let rhoSuccess = Color(light: 0x226F48, dark: 0x5CB88A)
    static let rhoDanger = Color(light: 0xB4362A, dark: 0xFF8276)
    static let rhoMerged = Color(light: 0x8041B0, dark: 0xD49AFF)
    /// What the desktop marks work under way with.
    static let rhoBlue = Color(light: 0x3D63C8, dark: 0x7D9DE4)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// A project's badge, as the desktop draws it (rho-ui `badge.rs`): its
/// initials on a tile tinted by one of twelve OkLCH hues, picked from them.
// rho-ui-core: the desktop shows a project's own icon in place of its
// initials (rho-ui `project_icon.rs`: spotted in `GitFolder::icon`, read
// through the daemon, drawn with resvg); reading and drawing it is
// rho-ui's, which the phone has no way to do yet.
struct ProjectBadge: View {
    let project: String
    let side: CGFloat

    var body: some View {
        let initials = Self.initials(project)
        let hue = Double(Self.hash(initials) % 12) * 30
        let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(side * ProjectLayout.badgeCornerRatio)))
        shape
            .fill(Color(oklch: (0.97, 0.032, hue), dark: (0.30, 0.05, hue)))
            .overlay(
                shape.strokeInside(
                    Color(oklch: (0.89, 0.05, hue), dark: (0.36, 0.06, hue)),
                    lineWidth: Stroke.half.points
                )
            )
            .overlay {
                Text(initials)
                    .font(.system(size: side * ProjectLayout.badgeTextRatio, weight: .semibold))
                    .foregroundStyle(Color(oklch: (0.50, 0.145, hue), dark: (0.82, 0.11, hue)))
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }

    /// The desktop's rule (rho-ui `repo.rs`): the first letters of the first
    /// two words ("rho-ui" is "RU"), or the first and last letter of one.
    static func initials(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        guard let first = words.first else { return "?" }
        let second = words.dropFirst().first
        let letters = second.map { "\(first.first!)\($0.first!)" } ?? "\(first.first!)\(first.last!)"
        return letters.uppercased()
    }

    private static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}

/// The projects a session works in, as the desktop draws them (rho-ui
/// `project_stack.rs`): one badge, or up to three overlapped, the first on
/// top, each cut from the next by a ring of the surface under them.
struct ProjectStack: View {
    let projects: [String]
    /// The color under the stack.
    var surface = Color(uiColor: .secondarySystemGroupedBackground)
    @ScaledLayout private var layout

    var body: some View {
        let side = layout[ProjectLayout.badgeSide]
        let ring = side * ProjectLayout.stackRingRatio
        // Each starts 55% of a badge after the one before it.
        HStack(spacing: -side * ProjectLayout.stackOverlapRatio) {
            ForEach(Array(projects.prefix(ProjectLayout.stackCount).enumerated()), id: \.offset) { n, project in
                // One badge stands as it is; stacked, each is ringed.
                if projects.count > 1 {
                    ProjectBadge(project: project, side: side)
                        // The ring shows outside the badge without adding
                        // to the stack's layout, as it did before.
                        .background(
                            surface,
                            in: .rect(cornerRadius: side * ProjectLayout.stackRingCornerRatio).inset(by: -ring)
                        )
                        .zIndex(Double(-n))
                } else {
                    ProjectBadge(project: project, side: side)
                        .zIndex(Double(-n))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Color {
    /// An OkLCH color, one for each appearance.
    init(oklch light: (Double, Double, Double), dark: (Double, Double, Double)) {
        self.init(uiColor: UIColor { traits in
            let (l, c, h) = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(oklch: l, c, h)
        })
    }
}

private extension UIColor {
    convenience init(oklch l: Double, _ c: Double, _ h: Double) {
        let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let (lc, mc, sc) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
        let linear = [
            4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc,
            -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc,
            -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc,
        ].map { v -> CGFloat in
            let v = min(max(v, 0), 1)
            return CGFloat(v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055)
        }
        self.init(red: linear[0], green: linear[1], blue: linear[2], alpha: 1)
    }
}

/// How long ago, as the desktop's list says it: "now", "33m", "4h", "2d".
func shortAge(_ unixSeconds: Int64, now: Date) -> String {
    shortSpan(Int64(now.timeIntervalSince1970) - unixSeconds)
}

/// A span of `seconds` as the desktop's list says it: "now", "33m", "4h",
/// "2d", "3w".
func shortSpan(_ seconds: Int64) -> String {
    let seconds = max(0, seconds)
    switch seconds {
    case ..<60: return "now"
    case ..<3600: return "\(seconds / 60)m"
    case ..<86_400: return "\(seconds / 3600)h"
    case ..<(86_400 * 7): return "\(seconds / 86_400)d"
    default: return "\(seconds / (86_400 * 7))w"
    }
}

extension ConnectionState {
    /// The one line a machine's row says, or nil once connected.
    var line: String? {
        switch self {
        case .connected: nil
        case .connecting: "Connecting…"
        case .stalled, .reconnecting: "Reconnecting…"
        case .suspended: "Paused"
        case let .failed(failure): failure.line
        }
    }

    var isConnected: Bool { if case .connected = self { true } else { false } }

    var isFailed: Bool { if case .failed = self { true } else { false } }

    var isSuspended: Bool { if case .suspended = self { true } else { false } }
}

extension ConnectionFailure {
    /// What the phone tells the user, in rho-ui's words where it has them
    /// (`machines.rs`, `settings_view/machines/bridge.rs`). The phone never
    /// restarts or stops a daemon, so it offers no restart.
    var line: String {
        switch self {
        case .olderDaemon, .olderRho: "Rho there is older than this app. Update it to connect."
        case .newerDaemon: "Rho there is newer than this app. Update the app to connect."
        case let .refused(refusal): refusal.line
        case let .notBack(why), let .failed(why): "Can't reach: \(why)"
        case .stopped: "Rho there is stopped."
        }
    }
}

extension BridgeRefusal {
    var line: String {
        switch self {
        case .token: "The bridge refused this device's token. Pair again."
        case let .host(name): "The bridge refused the name \(name)."
        case .untrusted: "ws:// is unencrypted here. Use wss://."
        case .cleartext: "A public address needs wss://."
        case .noToken: "No token for this machine. Pair again."
        case .keychain: "Couldn't read the Keychain."
        case let .certificate(_, problem): "The bridge's certificate \(certificateWords(problem: problem))."
        }
    }
}

/// Why something didn't happen, in rho's words or the OS's, in red.
struct ProblemLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Color.rhoDanger)
    }
}

private struct FieldBox: ViewModifier {
    let focus: FocusState<Bool>.Binding
    @ScaledLayout private var layout

    func body(content: Content) -> some View {
        let box = ConcentricRectangle(corners: .concentric(minimum: .fixed(Radius.field.points)))
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, layout[Field.horizontalInset])
            .padding(.vertical, layout[Field.verticalInset])
            .frame(minHeight: max(Control.hitArea.points, layout[Field.height]))
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
            .onTapGesture { focus.wrappedValue = true }
            .background(.background, in: box)
            .overlay(box.strokeInside(.secondary.opacity(0.5), lineWidth: Stroke.hairline.points))
    }
}

extension View {
    /// A text field's box on a card: left-aligned in a bordered rounded
    /// rectangle, so it reads as a field rather than a capsule like the
    /// buttons, taller rather than cut short when the card is short of
    /// room, and focusing the field on a tap anywhere in it: the field
    /// inside is `.focused(focus)`.
    func fieldBox(focus: FocusState<Bool>.Binding) -> some View {
        modifier(FieldBox(focus: focus))
    }
}

extension String {
    /// The text as a sentence starts, its first letter a capital: for rho's
    /// messages, which start in lowercase.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}
