import SwiftUI

// MARK: - Code-shot marks on timeline blocks (code-shots plan section 11)
//
// What it covers: a code shot's moment ticks and part seams drawn on its block (one Canvas for all of them: no view draws a
// moment), each tick named on hover through the strip's one anchor (InstantTooltipController.show(label:from:target:)); and
// the small head on an item tied to a moment, «Tied to moment “shatter”» on hover (true with Linkage off too: the tie stays,
// only the following waits). A tick is a thin white line in a dark casing from below the name row to a head on the block's
// bottom edge; a follower carries the same head at the second tied to the moment, so an item on its moment sits right under
// (or over) the shot's tick. Both are drawn at their true second, clipped to the block (a moment at the very start shows half
// its head), and a tied second outside the item draws no head. A seam is a faint dashed line. They sit inside their block,
// before its gestures, so a press on them still selects, drags or splits the block. Only a narrow target per tick or head
// takes the hover, kept inside the block: a clear frame, as a marker's cap is (hover follows a view's frame), never over a
// neighbour's trim handle; no continuous hover (the timeline's scrub owns the only one: checks/timeline-drag-wiring.sh).
// What it doesn't: where they fall (CodeShotMarks.layout, MomentTieMark), what is tied (plan section 6), the block itself.

/// The ticks and seams of one code shot's block.
struct CodeShotMarksView: View {
    let layout: CodeShotMarks.Layout
    let width: Double
    let height: Double
    @State private var anchor = TooltipAnchorBox()
    /// The tick under the pointer, by name (a page names each moment once): a box, not state, so hovering redraws nothing.
    /// Entering the next tick comes before leaving the last (instant-tooltips.md section 5, item 3), so only the tick still
    /// named hides the bubble.
    @State private var hover = HoverBox()

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let top = MomentHead.lineTop(height: height)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                PerfCounters.canvas(Self.self)
                for x in layout.seams { drawSeam(at: x, in: &context, height: size.height) }
                for tick in layout.ticks { drawTick(at: tick.x, top: top, in: &context, height: size.height) }
            }
            .allowsHitTesting(false)
            ForEach(layout.ticks, id: \.name) { tick in
                let target = MomentHead.target(x: tick.x, top: top, width: width, height: height)
                if !target.isEmpty {
                    Color.clear
                        .frame(width: target.width, height: target.height)
                        .contentShape(Rectangle())
                        .onHover { inside in hovered(tick.name, inside: inside, target: target) }
                        .offset(x: target.minX, y: target.minY)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(TooltipAnchorLayer(box: anchor))
    }

    private func hovered(_ name: String, inside: Bool, target: CGRect) {
        if inside {
            hover.tick = name
            InstantTooltipController.shared.show(label: Text(verbatim: String(format: L10n("Moment “%@”"), name)), from: anchor,
                                                 target: target)
        } else if hover.tick == name {
            hover.tick = nil
            InstantTooltipController.shared.hide(owner: anchor)
        }
    }

    private func drawTick(at x: Double, top: Double, in context: inout GraphicsContext, height: Double) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: top))
        line.addLine(to: CGPoint(x: x, y: height - MomentHead.size.height))
        context.stroke(line, with: .color(MomentHead.casing), lineWidth: 3)
        context.stroke(line, with: .color(MomentHead.fill), lineWidth: 1.25)
        MomentHead.draw(at: x, in: &context, height: height)
    }

    private func drawSeam(at x: Double, in context: inout GraphicsContext, height: Double) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: height))
        context.stroke(line, with: .color(.black.opacity(0.25)), style: StrokeStyle(lineWidth: 2.5, dash: [3, 3]))
        context.stroke(line, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    private final class HoverBox {
        var tick: String?
    }
}

/// The head on an item tied to a code shot's moment, at the second tied to it, «Tied to moment “shatter”» on hover; nothing
/// when that second lies outside the item.
struct MomentTieMarkView: View {
    let mark: MomentTieMark
    let pps: Double
    let width: Double
    let height: Double

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let x = mark.offset * pps
        if x >= 0, x <= width {
            let target = MomentHead.target(x: x, top: height - MomentHead.size.height - 1, width: width, height: height)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    PerfCounters.canvas(Self.self)
                    MomentHead.draw(at: x, in: &context, height: size.height)
                }
                .allowsHitTesting(false)
                // Resolved when the bubble shows, in the app's language then (this block is compared by value and may not be
                // drawn again after a language switch).
                Color.clear
                    .frame(width: target.width, height: target.height)
                    .contentShape(Rectangle())
                    .instantHelp("Tied to moment “\(mark.moment)”")
                    .offset(x: target.minX, y: target.minY)
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }
}

/// A moment's head: a small triangle pointing up from a block's bottom edge, white in a dark casing on any picture or fill.
struct MomentHead: Shape {
    static let size = CGSize(width: 8, height: 6)
    /// Half the width of the hover target around a tick or a head.
    static let hitHalfWidth = 5.0
    static let fill = Color.white
    static let casing = Color.black.opacity(0.6)

    /// Where a tick's line starts: below the block's name row, or lower down a short block.
    static func lineTop(height: Double) -> Double { min(15, height * 0.45) }

    /// A head on a block's bottom edge at `x` (its tip up), white in a dark casing.
    static func draw(at x: Double, in context: inout GraphicsContext, height: Double) {
        let head = MomentHead().path(in: CGRect(x: x - size.width / 2, y: height - size.height, width: size.width, height: size.height))
        context.fill(head, with: .color(fill))
        context.stroke(head, with: .color(casing), lineWidth: 1)
    }

    /// The hover target around `x`, from `top` to the block's bottom, kept inside the block: never over a neighbour's trim
    /// handle. Empty when nothing of it is inside.
    static func target(x: Double, top: Double, width: Double, height: Double) -> CGRect {
        let around = CGRect(x: x - hitHalfWidth, y: top, width: 2 * hitHalfWidth, height: max(1, height - top))
        let inside = around.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        return inside.isNull ? .zero : inside
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
