import SwiftUI
import Textual

/// rho-mobile's design tokens: layout lengths named for the relationship
/// they express, as rho-ui's `design.rs` names them. The point in each
/// token is its size at the default text size; through `ScaledLayout` it
/// grows with Dynamic Type, the phone's counterpart of rho-ui's rems.
///
/// Fixed geometry says so on the token: a hairline, the platform's 44 pt
/// hit area, an image's own pixels, or the composed system surfaces in the
/// notification mockups. Everything else scales. Where SwiftUI already has
/// the right default (a stack's ordinary spacing, or `.padding()` at the
/// platform's inset), use the default rather than a token.
struct LayoutLength: Sendable {
    /// Points at the default text size.
    let points: CGFloat
    /// Whether it grows with Dynamic Type.
    let scalesWithText: Bool

    init(_ points: CGFloat, scalesWithText: Bool = true) {
        self.points = points
        self.scalesWithText = scalesWithText
    }
}

/// The lengths of one view, scaled as its text is. Use
/// `@ScaledLayout(relativeTo:) private var layout`, then `layout[token]`.
/// Most of the app uses `.subheadline`, the rows' own text size; surfaces
/// that mirror body text pass `.body`.
@propertyWrapper
struct ScaledLayout: DynamicProperty {
    /// One point at the current text size; the tokens multiply it.
    @ScaledMetric private var unit: CGFloat

    init(relativeTo style: Font.TextStyle = .subheadline) {
        _unit = ScaledMetric(wrappedValue: 1, relativeTo: style)
    }

    var wrappedValue: LayoutScale { LayoutScale(unit: unit) }
}

/// Resolves tokens for one view at its text size.
struct LayoutScale {
    let unit: CGFloat

    subscript(length: LayoutLength) -> CGFloat {
        length.scalesWithText ? length.points * unit : length.points
    }
}

private struct ScaledPadding: ViewModifier {
    let length: LayoutLength
    let edges: Edge.Set
    @ScaledLayout private var layout

    func body(content: Content) -> some View {
        content.padding(edges, layout[length])
    }
}

extension View {
    /// Pads with a layout token scaled for the current text size. Textual
    /// styles can't hold a property wrapper themselves; their bodies can
    /// still scale through this modifier.
    func scaledPadding(_ length: LayoutLength, edges: Edge.Set = .all) -> some View {
        modifier(ScaledPadding(length: length, edges: edges))
    }
}

extension ConcentricRectangle {
    /// Strokes inside the shape, as `strokeBorder` does. ConcentricRectangle
    /// isn't insettable, so clipping a doubled stroke keeps its outer edge on
    /// the shape and the width inside it.
    func strokeInside(_ content: some ShapeStyle, lineWidth: CGFloat) -> some View {
        stroke(content, lineWidth: lineWidth + lineWidth)
            .mask(self)
    }
}

/// Space by the relationship it expresses. These are rho-ui's names and
/// default sizes where the relationship is the same.
enum Space {
    /// Parts that must read as one continuous whole: lines of a patch, or
    /// a quote's rule against its text. Zero has no size to scale.
    static let joined = LayoutLength(0, scalesWithText: false)
    /// Between the parts of one thing, as rho-ui's `space::PART`: a mark
    /// and its count, the two halves of one fact, or lines inside one fold.
    static let part = LayoutLength(4)
    /// Between small related marks that form one cluster, but are distinct
    /// enough not to read as parts: a row's facts, a pin beside its state,
    /// or a compact label and its mark.
    static let compact = LayoutLength(6)
    /// Between separate controls side by side, and from a control to the
    /// label beside it, as rho-ui's `space::SIBLING`. SwiftUI's ordinary
    /// stack spacing is already this relationship; state it only where a
    /// custom layout needs the value.
    static let sibling = LayoutLength(8)
    /// A pane's edge to the content inside it, as rho-ui's `PANE_INSET`:
    /// the same length as a sibling, named for the edge relationship.
    static let paneInset = sibling
    /// Between a row's text and its trailing actions, or a row icon and a
    /// text group, as rho-ui's `space::GROUP`.
    static let group = LayoutLength(12)
}

/// Controls and rows.
enum Control {
    /// iOS's least comfortable hit area. Fixed because it is a physical
    /// target for a finger, not a length of text.
    static let hitArea = LayoutLength(44, scalesWithText: false)
}

/// Bot face sizes, matching rho-ui's 1.5–1.75 rem face marks and picker cells.
enum BotFaceSize {
    /// Beside a bot's name in a list row or settings row.
    static let row = LayoutLength(24)
    /// Above the composer in a bot's chat session (`BESIDE`).
    static let session = LayoutLength(28)
    /// Inside one face picker cell.
    static let picker = LayoutLength(36)
    /// One selectable face picker cell.
    static let pickerCell = LayoutLength(56)
}

/// A row's own geometry.
enum Row {
    /// Between a row's title line and the detail under it.
    static let detail = LayoutLength(2)
    /// Padding that keeps a row's text off its own top and bottom while the
    /// row still reads as one line.
    static let verticalInset = LayoutLength(4)
    /// How far a child row sits in from its parent: one step of the list's
    /// tree, distinct from the parent's own text.
    static let nestedIndent = LayoutLength(16)
    /// A work or state icon's column: wide enough for the platform's small
    /// progress spinner, so the labels after every icon share one edge.
    static let iconColumn = LayoutLength(22)
    /// The center of an icon column as a share of its width, where a
    /// connector or folded child row aligns.
    static let iconCenterRatio: CGFloat = 0.5
    /// A device icon's column: wider than a state icon because the device
    /// glyphs are pictorial rather than marks.
    static let deviceIconColumn = LayoutLength(28)
    /// Between a compact glyph and the text group it belongs to: wider
    /// than a sibling because the glyph's own shape carries little ink.
    static let glyphText = LayoutLength(10)
    /// The check dot beside a pull request's progress, rho-ui's 0.375 rem.
    static let checkDot = LayoutLength(6)
}

/// The lines and strokes that divide or outline. Fixed because they are
/// physical geometry, not lengths of text.
enum Stroke {
    /// A one-point rule, as the transcript's step connector and table grid.
    static let hairline = LayoutLength(1, scalesWithText: false)
    /// A half-point badge outline, fixed because it is a stroke rather than
    /// a measure of text.
    static let half = LayoutLength(0.5, scalesWithText: false)
}

/// Corner radii. Fixed unless a radius derives from a scaled container:
/// like iOS's own bubbles and cards, their shape stays constant while the
/// text inside grows.
enum Radius {
    /// A small content box: output, code, a notice's detail, or a picture.
    static let content = LayoutLength(10, scalesWithText: false)
    /// A row-height card in the transcript, such as a child session.
    static let rowCard = LayoutLength(12, scalesWithText: false)
    /// A prompt bubble: round enough to read as a message, not as a card.
    static let promptBubble = LayoutLength(18, scalesWithText: false)
    /// A sheet-like card or scanner surface floating over the screen.
    static let card = LayoutLength(22, scalesWithText: false)
    /// A field box's least corner inside a card. Near the card's corners
    /// the box follows the container; in the card's middle no corner is
    /// near enough to follow, and a concentric corner there resolves to
    /// zero, so the box keeps this radius of its own.
    static let field = LayoutLength(12, scalesWithText: false)
    /// The squared end of a rule that is itself only a few points wide.
    static let ruleEnd = LayoutLength(2, scalesWithText: false)
}

/// A field the user types into.
enum Field {
    /// From a field box's edge to its text horizontally: wide enough that
    /// the cursor does not touch the border, narrower than a screen inset.
    static let horizontalInset = LayoutLength(14)
    /// From a field box's edge to its text vertically: enough for one line
    /// of subheadline text to sit centered in the box.
    static let verticalInset = LayoutLength(12)
    /// A field box's minimum height: the hit area plus the small visual
    /// margin that keeps a large glass button beside it from towering over it.
    static let height = LayoutLength(50)
}

/// A pill: a tag that names something in a line, as rho-ui's `pill`.
enum Pill {
    /// From a pill's end to its text horizontally, as rho-ui's `pill::PAD_X`.
    static let padX = LayoutLength(6)
    /// Above and below a pill's text beyond its font's line height.
    static let padY = LayoutLength(2)
}

/// The composer's geometry. Its one action is the first customer of the
/// token model: the button's circle sits `cornerInset` from the field's
/// rounded end, so the circle and the field end are concentric.
enum ComposerLayout {
    /// Match the scrolling text view’s default line fragment padding and
    /// vertical text container inset in the sizing text and placeholder.
    static let linePadding = LayoutLength(5, scalesWithText: false)
    static let textInset = LayoutLength(8, scalesWithText: false)
    /// The action's filled circle, scaled relative to `.title` independently
    /// of the composer's body text.
    static let buttonGlyph = LayoutLength(30)
    /// From the field's rounded end to the button circle. This is also the
    /// field corner's inset: `end` is the circle plus this inset on both
    /// sides, never less than the hit area. Fixed because it is the control's
    /// own geometry, as the composer's `end` contract defines it.
    static let cornerInset = LayoutLength(10, scalesWithText: false)
    /// The composer's end corner as a share of its end square: half makes
    /// the end a semicircle concentric with the circular button inside it.
    static let endCornerRatio: CGFloat = 0.5
    /// Physical minimum for a thumbnail. Pictures grow with the
    /// end controls; file chips fit their text and remove target.
    static let attachmentHeight = LayoutLength(64, scalesWithText: false)
    /// A file attachment chip's widest width: enough for its icon and a
    /// useful part of the file's name before the row scrolls sideways.
    static let attachmentFileWidth = LayoutLength(192)
    /// The visible remove mark. Fixed because its control already has the
    /// platform's hit area; growing the mark would cover the picture it removes.
    static let attachmentRemoveGlyph = LayoutLength(18, scalesWithText: false)
    /// From an image attachment's corner to its remove mark. Fixed for the
    /// same reason as the mark.
    static let attachmentRemoveInset = LayoutLength(4, scalesWithText: false)
}

/// Transcript-specific relationships.
enum TranscriptLayout {
    /// From a prompt bubble's edge to its text horizontally.
    static let promptHorizontalInset = LayoutLength(14)
    /// From a prompt bubble's edge to its text vertically.
    static let promptVerticalInset = LayoutLength(10)
    /// The width a prompt leaves at its leading edge, aligning it with the
    /// person's side of the conversation rather than the agent's column.
    static let promptOuterMargin = LayoutLength(48)
    /// A provider's logo beside its model's name in a handoff: about the
    /// height of the footnote text's capitals and descenders together.
    static let modelLogo = LayoutLength(14)
    /// From a child-session card's edge to its label.
    static let childCardInset = LayoutLength(12)
    /// From a notice detail card's edge to its Markdown horizontally.
    static let noticeHorizontalInset = LayoutLength(12)
    /// From a notice detail card's edge to its Markdown vertically.
    static let noticeVerticalInset = LayoutLength(8)
    /// How close the scroll view's bottom must be for new rows to keep it
    /// pinned: enough slop for rounding and a short row, without following
    /// when the user has scrolled a message upward.
    static let bottomFollowTolerance = LayoutLength(32)
    /// A reaction on the edge of the message it answers, rho-ui's 1 rem emoji.
    static let reaction = LayoutLength(16)
    /// How far a newly delivered reply rises as it fades in.
    static let arrivalRise = LayoutLength(8)
}

/// A subagent session's status line, in place of the composer while the
/// person writes nothing there.
enum StatusLayout {
    /// The usage ring's side, rho-ui's small progress circle at the
    /// footer text's size.
    static let usageRing = LayoutLength(16)
    /// The usage ring's stroke, growing with it rather than fixed as a
    /// hairline because it is the ring's own shape.
    static let usageRingLine = LayoutLength(2)
}

/// A surface a `ui` call shows. Its picture boxes are rho-ui's, in rems.
enum SurfaceLayout {
    /// The widest a card grows, rho-ui's 36 rem: a form reads badly
    /// stretched over a phone on its side.
    static let cardMaxWidth = LayoutLength(576)
    /// The least an input in a row takes before the row wraps, rho-ui's
    /// ten rem.
    static let leastFill = LayoutLength(160)
    /// The same for a date and a time: the system's compact picker, which
    /// doesn't shrink, and its Clear button.
    static let leastMoment = LayoutLength(280)
    /// An upright divider's least height: one line of the text beside it.
    static let uprightDivider = LayoutLength(16)
    /// Picture boxes, by the size a surface names.
    static let iconSide = LayoutLength(20)
    static let avatarSide = LayoutLength(28)
    static let smallWidth = LayoutLength(128)
    static let smallHeight = LayoutLength(80)
    static let mediumWidth = LayoutLength(256)
    static let mediumHeight = LayoutLength(160)
    static let largeWidth = LayoutLength(448)
    static let largeHeight = LayoutLength(256)
}

/// A request card above the composer.
enum CardLayout {
    /// From a floating card's edge to the content it holds: narrower than
    /// the screen inset so the glass edge reads as part of the card.
    static let inset = LayoutLength(14)
    /// Between the tightly coupled sections of one input card: its header,
    /// its form and any problem line.
    static let section = LayoutLength(10)
    /// The most of the screen's height the card's title and detail take
    /// before they scroll, leaving the answers and composer in view. The
    /// cap scales with the text, as the lengths inside it do: a fixed
    /// share of the screen would clip at accessibility sizes what fits
    /// whole at the default.
    static let headerHeightShare: CGFloat = 0.25
}

/// Pictures in a transcript.
enum PictureLayout {
    /// A tile's height, rho-ui's ten-rem image height at the default text
    /// size, scaling with body text.
    static let tileHeight = LayoutLength(160)
    /// The widest a missing or loading tile is, in multiples of its height:
    /// the shape of a landscape screenshot.
    static let placeholderWidthRatio: CGFloat = 1.5
    /// The tallest an image embedded in a message is at the default text
    /// size: rho-ui's 24 rem.
    static let messageMaxHeight = LayoutLength(384)
    /// The card shown for an unreadable message image. Fixed because the
    /// placeholder is a fallback footprint in the transcript, not a measure
    /// of the text it can't show.
    static let missingCardWidth = LayoutLength(320, scalesWithText: false)
    /// From a missing-image card's top or bottom to its two text lines.
    /// Fixed because the lines themselves already grow with Dynamic Type.
    static let missingCardInset = LayoutLength(12, scalesWithText: false)
    /// Between the missing image's name and why it can't show, constant as
    /// the two lines' own leading grows.
    static let missingLineGap = LayoutLength(2, scalesWithText: false)
    /// A message image's corner radius as a share of its own width, so the
    /// shape follows the picture rather than the text size.
    static let imageCornerRatio: CGFloat = 0.02
}

/// A project badge and the stack of badges.
enum ProjectLayout {
    /// One badge's side at the row's text size.
    static let badgeSide = LayoutLength(22)
    /// A badge's corner as a share of its side, the rounded square rho-ui
    /// draws for project initials.
    static let badgeCornerRatio: CGFloat = 0.25
    /// The initials' size as a share of the badge.
    static let badgeTextRatio: CGFloat = 0.5
    /// The ring of surface around a stacked badge as a share of its side.
    static let stackRingRatio: CGFloat = 0.07
    /// The ring's corner as a share of the badge: the badge's corner plus
    /// one ring width, so the ring is concentric with the badge it frames.
    static let stackRingCornerRatio: CGFloat = 0.32
    /// How much each stacked badge overlaps the one before it, as a share
    /// of its side; negative spacing moves it back by this much.
    static let stackOverlapRatio: CGFloat = 0.45
    /// The most badges the stack shows: enough to say the session spans
    /// projects without taking the row's width.
    static let stackCount = 3
}

/// Pairing surfaces.
enum PairLayout {
    /// The scanner's square shape: the camera preview is as tall as it is wide.
    static let scannerAspectRatio: CGFloat = 1
    /// The QR card's greatest width: a fixed scanning target rather than a
    /// text length, so larger type doesn't push it off the sheet.
    static let qrMaxWidth = LayoutLength(280, scalesWithText: false)
    /// Between the QR card's sections vertically.
    static let section = LayoutLength(20)
    /// The padding that keeps the minting spinner visibly centered while no
    /// code exists yet; fixed because the spinner itself doesn't scale.
    static let mintingPadding = LayoutLength(80, scalesWithText: false)
}

/// Compact content boxes in the transcript.
enum BoxLayout {
    /// From a small content box's edge to what it holds: wide enough to
    /// separate prose from the fill, narrower than a floating card.
    static let inset = LayoutLength(12)
    /// From a dense monospaced output box's edge to its lines, tighter so
    /// more columns stay visible.
    static let outputInset = LayoutLength(10)
}

/// Tables in Markdown, drawn as grouped-list cards.
enum TableLayout {
    /// Above and below a cell's text.
    static let cellVerticalInset = LayoutLength(8)
    /// From a cell's side to its text.
    static let cellHorizontalInset = LayoutLength(12)
    /// The faded edge that says a wide table continues sideways. Fixed
    /// because it is a scroll affordance at the screen's edge, not a text length.
    static let overflowFadeWidth = LayoutLength(28, scalesWithText: false)
}

/// Textual's font-relative Markdown lengths. These are already in units of
/// the current font, so they need no `ScaledLayout`; the numbers name the
/// same relationships as the point tokens above.
enum MarkdownLayout {
    /// Extra line spacing in a heading, as GitHub's compact headings.
    static let headingLine = FontScaled<CGFloat>.fontScaled(0.125)
    /// A heading's separation from the blocks around it.
    static let headingBlock = FontScaled<StructuredText.BlockSpacing>.fontScaled(top: 1.2, bottom: 0.5)
    /// Extra line spacing in prose.
    static let proseLine = FontScaled<CGFloat>.fontScaled(0.2)
    /// A prose block's separation from what follows it.
    static let proseBlock = FontScaled<StructuredText.BlockSpacing>.fontScaled(top: 0, bottom: 0.6)
    /// A quote rule's width, as a share of the quote's font.
    static let quoteRuleWidth = FontScaled<CGFloat>.fontScaled(0.2)
    /// Between a quote's rule and its text.
    static let quoteInset = FontScaled<CGFloat>.fontScaled(0.8)
    /// Extra line spacing in monospaced code.
    static let codeLine = FontScaled<CGFloat>.fontScaled(0.25)
    /// A thematic break's separation from the blocks around it.
    static let thematicBreakBlock = FontScaled<StructuredText.BlockSpacing>.fontScaled(top: 0.6, bottom: 1.2)
}

/// Markdown sizes that are proportions of type rather than layout lengths.
enum MarkdownScale {
    /// Inline code, slightly smaller than its prose so its box doesn't
    /// stretch the line.
    static let inlineCode: CGFloat = 0.9
    /// Code blocks, slightly smaller than inline code because their lines
    /// are dense and scroll sideways.
    static let codeBlock: CGFloat = 0.88
    /// Heading sizes by level, rho-ui's GitHub-like scale.
    static let headings: [CGFloat] = [2, 1.6, 1.3, 1.15, 1, 0.9]
    /// How much wider than its container a table may grow before it scrolls,
    /// wide enough that long cells keep phrases together first.
    static let tableOverflowWidth: CGFloat = 2.5
}

/// The notification mockups reproduce surfaces iOS itself draws. Their
/// dimensions stay fixed at the system's composed geometry: changing the
/// app's Dynamic Type size must not redraw the lock screen or home screen.
enum SystemMockupLayout {
    /// Above the lock screen's date.
    static let lockDateTop = LayoutLength(64, scalesWithText: false)
    /// The lock screen clock's size.
    static let lockClock = LayoutLength(96, scalesWithText: false)
    /// From a screen edge to a notification or menu.
    static let screenInset = LayoutLength(10, scalesWithText: false)
    /// Below an expanded notification and its actions.
    static let expandedBottom = LayoutLength(120, scalesWithText: false)
    /// Below a collapsed notification.
    static let collapsedBottom = LayoutLength(140, scalesWithText: false)
    /// Above the home screen's first row under a banner.
    static let homeTop = LayoutLength(140, scalesWithText: false)
    /// Above the banner itself.
    static let bannerTop = LayoutLength(8, scalesWithText: false)
    /// Between an expanded notification and its action menu.
    static let notificationActionGap = LayoutLength(8, scalesWithText: false)
    /// Inside a notification card.
    static let cardInset = LayoutLength(14, scalesWithText: false)
    /// A notification card's corner.
    static let cardRadius = LayoutLength(24, scalesWithText: false)
    /// The app icon in a notification.
    static let notificationIcon = LayoutLength(38, scalesWithText: false)
    /// Between a notification's icon and its text.
    static let notificationIconGap = LayoutLength(10, scalesWithText: false)
    /// Between the lines inside a notification.
    static let notificationLineGap = LayoutLength(1, scalesWithText: false)
    /// A notification action row's height.
    static let actionHeight = LayoutLength(48, scalesWithText: false)
    /// Inside an action row horizontally.
    static let actionInset = LayoutLength(16, scalesWithText: false)
    /// The action menu's width.
    static let actionMenuWidth = LayoutLength(280, scalesWithText: false)
    /// Between home-screen icon columns.
    static let homeColumnGap = LayoutLength(24, scalesWithText: false)
    /// Between home-screen icon rows.
    static let homeRowGap = LayoutLength(28, scalesWithText: false)
    /// A home-screen icon's side.
    static let homeIcon = LayoutLength(62, scalesWithText: false)
    /// A home-screen icon placeholder's corner.
    static let homeIconRadius = LayoutLength(14, scalesWithText: false)
    /// From the home screen's edge to its icon grid.
    static let homeGridInset = LayoutLength(28, scalesWithText: false)
    /// iOS's continuous app-icon corner, approximated as a share of side.
    static let appIconCornerRatio: CGFloat = 0.225
    /// The home screen's four icon columns.
    static let homeIconColumns = 4
    /// The count of icons that fills the mock home screen behind a banner.
    static let homeIconCount = 20
}

/// AppIcon.icon's rho.svg in its own coordinates, scaled to the navigation bar.
struct InboxMark: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private static let side = LayoutLength(34, scalesWithText: false)
    private static let gear = LayoutLength(16, scalesWithText: false)

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 1024
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: 62.05, y: 68.48)
            context.scaleBy(x: 1.8249, y: 1.8249)
            var stem = Path()
            stem.move(to: CGPoint(x: 175.34, y: 196.86))
            stem.addLine(to: CGPoint(x: 137.5, y: 374.88))
            context.stroke(stem, with: .foreground, style: StrokeStyle(lineWidth: 64, lineCap: .round))
            context.translateBy(x: 256, y: 214)
            context.rotate(by: .degrees(12))
            context.fill(Path(ellipseIn: CGRect(x: -114.46, y: -121.65, width: 228.92, height: 243.3)), with: .foreground)
        }
        .foregroundStyle(contrast == .increased ? Color.primary : .rhoAccent)
        .frame(width: Self.side.points, height: Self.side.points)
        .background(LinearGradient(
            colors: [Color(light: 0xFFEEDD, dark: 0x3A2C34), Color(light: 0xFFD9C2, dark: 0x1F1820)],
            startPoint: .top, endPoint: .bottom
        ), in: Circle())
        .frame(width: Control.hitArea.points, height: Control.hitArea.points)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "gearshape.fill")
                .resizable()
                .scaledToFit()
                .frame(width: Self.gear.points, height: Self.gear.points)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Color.primary)
                .background(.background, in: Circle())
        }
        .accessibilityHidden(true)
    }
}
