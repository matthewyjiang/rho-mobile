import RhoMobileCore
import SwiftUI

/// What a child asks of the `SurfaceRowLayout` it is in.
struct SurfaceRowPart: LayoutValueKey {
    enum Width: Equatable {
        /// Its own.
        case own
        /// At least the row's `leastFill`, and this share of the width the
        /// row has left. One that `keepsOwn` is never narrower than its own
        /// either, as a date picker, which doesn't shrink.
        case fills(Double, keepsOwn: Bool)
        /// Its own, and as tall as its line: an upright divider.
        case stands
    }

    static let defaultValue = Width.own
}

/// A surface's row, as rho-ui's desktop lays one out: children side by
/// side, on as many lines as they need. SwiftUI's stacks don't wrap.
struct SurfaceRowLayout: Layout {
    let justify: Justify
    let align: Align
    /// Between children, and between lines.
    let spacing: CGFloat
    /// The least width of a child that fills the row, unless the row is
    /// narrower.
    let leastFill: CGFloat

    private struct Line {
        var children: [(index: Int, width: CGFloat)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let lines = lines(of: subviews, within: proposal.width)
        let widest = lines.map(\.width).max() ?? 0
        let gaps = spacing * CGFloat(max(0, lines.count - 1))
        let width = proposal.width.map { $0.isFinite ? $0 : widest } ?? widest
        return CGSize(width: width, height: lines.map(\.height).reduce(gaps, +))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for line in lines(of: subviews, within: bounds.width) {
            let (start, gap) = spread(line, over: bounds.width)
            var x = bounds.minX + start
            for child in line.children {
                let subview = subviews[child.index]
                let stands = subview[SurfaceRowPart.self] == .stands
                let proposal = ProposedViewSize(width: child.width, height: stands ? line.height : nil)
                let drop: CGFloat = switch align {
                case .start: 0
                case .center: 0.5
                // A field beside a button is as tall as its label and box
                // together: on the bottom edge the button is level with
                // the box, where stretching would make it as tall.
                case .end, .stretch: 1
                }
                let height = stands ? line.height : subview.sizeThatFits(proposal).height
                subview.place(at: CGPoint(x: x, y: y + (line.height - height) * drop), proposal: proposal)
                x += child.width + gap
            }
            y += line.height + spacing
        }
    }

    /// The children by line, each with its width, in a row `width` wide:
    /// one line of their own widths where it isn't said.
    private func lines(of subviews: Subviews, within width: CGFloat?) -> [Line] {
        let room = width ?? .infinity
        var lines = [Line()]
        for (index, subview) in subviews.enumerated() {
            let own = switch subview[SurfaceRowPart.self] {
            // Not a field's own, which is its text's: the row would move as
            // the person types.
            case .fills(_, keepsOwn: false): leastFill
            case .fills(_, keepsOwn: true): max(leastFill, subview.sizeThatFits(.unspecified).width)
            case .own, .stands: subview.sizeThatFits(.unspecified).width
            }
            let least = min(own, room)
            let gap = lines[lines.count - 1].children.isEmpty ? 0 : spacing
            // A row in a row is given the width it asked for, to a rounding.
            let slack = Stroke.half.points
            if gap > 0, lines[lines.count - 1].width + gap + least > room + slack {
                lines.append(Line(children: [(index, least)], width: least))
            } else {
                lines[lines.count - 1].children.append((index, least))
                lines[lines.count - 1].width += gap + least
            }
        }
        return lines.map { line in
            var line = line
            if room.isFinite { fill(&line, to: room, subviews) }
            line.height = line.children.map { child in
                subviews[child.index].sizeThatFits(ProposedViewSize(width: child.width, height: nil)).height
            }.max() ?? 0
            return line
        }
    }

    /// Shares the width `line` leaves of `room` among the children that
    /// fill it.
    private func fill(_ line: inout Line, to room: CGFloat, _ subviews: Subviews) {
        let shares = line.children.map { child -> CGFloat in
            guard case let .fills(share, _) = subviews[child.index][SurfaceRowPart.self] else { return 0 }
            return max(0, share)
        }
        let all = shares.reduce(0, +)
        let left = room - line.width
        guard all > 0, left > 0 else { return }
        for ix in shares.indices { line.children[ix].width += left * shares[ix] / all }
        line.width = room
    }

    /// Where `line` starts in `room`, and the gap between its children.
    private func spread(_ line: Line, over room: CGFloat) -> (start: CGFloat, gap: CGFloat) {
        let left = max(0, room - line.width)
        let count = CGFloat(line.children.count)
        return switch justify {
        case .start, .stretch: (0, spacing)
        case .center: (left * 0.5, spacing)
        case .end: (left, spacing)
        case .spaceBetween: (0, count > 1 ? spacing + left / (count - 1) : spacing)
        case .spaceAround: (left / count * 0.5, spacing + left / count)
        case .spaceEvenly: (left / (count + 1), spacing + left / (count + 1))
        }
    }
}
