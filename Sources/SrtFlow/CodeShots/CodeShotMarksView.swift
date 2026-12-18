import SwiftUI

// MARK: - Code-shot marks on timeline blocks (code-shots plan section 11)
//
// What it covers: a code shot's moment ticks and part seams drawn on its block (one Canvas for all of them: no view draws a
// moment), each tick named on hover through the strip's one anchor (InstantTooltipController.show(label:from:target:)); and
// the small head on an item tied to a moment, «Follows “shatter”» on hover. A tick is a thin white line in a dark casing from
// below the name row to a head on the block's bottom edge; a follower carries the same head at its anchor, so an item on its
// moment sits right under (or over) the shot's tick. A seam is a faint dashed line. Both sit inside their block, before its
// gestures, so a press on them still selects, drags or splits the block. Only a tick's narrow target takes the hover: a clear
// frame per tick, as a marker's cap is (hover follows a view's frame); no continuous hover (the timeline's scrub owns the only
// one: checks/timeline-drag-wiring.sh).
// What it doesn't: where they fall (CodeShotMarks.layout, MomentTieMark), what is tied (plan section 6), the block itself.

/// The ticks and seams of one code shot's block.
struct CodeShotMarksView: View {
    let layout: CodeShotMarks.Layout
    let height: Double
    @State private var anchor = TooltipAnchorBox()
    /// The tick under the pointer: a box, not state, so hovering redraws nothing. Entering the next tick comes before leaving
    /// the last (instant-tooltips.md section 5, item 3), so only the tick still named hides the bubble.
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
            ForEach(Array(layout.ticks.enumerated()), id: \.offset) { index, tick in
                let target = hitRect(at: tick.x, top: top)
                Color.clear
                    .frame(width: target.width, height: target.height)
                    .contentShape(Rectangle())
                    .onHover { inside in hovered(index, name: tick.name, inside: inside, target: target) }
                    .offset(x: target.minX, y: target.minY)
            }
        }
        .background(TooltipAnchorLayer(box: anchor))
    }

    private func hovered(_ index: Int, name: String, inside: Bool, target: CGRect) {
        if inside {
            hover.tick = index
            InstantTooltipController.shared.show(label: Text(verbatim: String(format: L10n("Moment “%@”"), name)), from: anchor,
                                                 target: target)
        } else if hover.tick == index {
            hover.tick = nil
            InstantTooltipController.shared.hide(owner: anchor)
        }
    }

    private func hitRect(at x: Double, top: Double) -> CGRect {
        CGRect(x: x - MomentHead.hitHalfWidth, y: top, width: 2 * MomentHead.hitHalfWidth, height: max(1, height - top))
    }

    private func drawTick(at x: Double, top: Double, in context: inout GraphicsContext, height: Double) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: top))
        line.addLine(to: CGPoint(x: x, y: height - MomentHead.size.height))
        context.stroke(line, with: .color(MomentHead.casing), lineWidth: 3)
        context.stroke(line, with: .color(MomentHead.fill), lineWidth: 1.25)
        let head = MomentHead().path(in: CGRect(x: x - MomentHead.size.width / 2, y: height - MomentHead.size.height,
                                                 width: MomentHead.size.width, height: MomentHead.size.height))
        context.fill(head, with: .color(MomentHead.fill))
        context.stroke(head, with: .color(MomentHead.casing), lineWidth: 1)
    }

    private func drawSeam(at x: Double, in context: inout GraphicsContext, height: Double) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: height))
        context.stroke(line, with: .color(.black.opacity(0.25)), style: StrokeStyle(lineWidth: 2.5, dash: [3, 3]))
        context.stroke(line, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    private final class HoverBox {
        var tick: Int?
    }
}

/// The head on an item tied to a code shot's moment, at the second that follows it, «Follows “shatter”» on hover.
struct MomentTieMarkView: View {
    let mark: MomentTieMark
    let pps: Double
    let width: Double
    let height: Double

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let half = MomentHead.size.width / 2
        ZStack(alignment: .bottomLeading) {
            Color.clear.allowsHitTesting(false)
            MomentHead()
                .fill(MomentHead.fill)
                .overlay { MomentHead().stroke(MomentHead.casing, lineWidth: 1) }
                .frame(width: MomentHead.size.width, height: MomentHead.size.height)
                .padding(.horizontal, MomentHead.hitHalfWidth - half)
                .contentShape(Rectangle())
                .instantHelp(verbatim: String(format: L10n("Follows “%@”"), mark.moment))
                .offset(x: min(max(mark.offset * pps, half), max(half, width - half)) - MomentHead.hitHalfWidth)
        }
        .frame(width: width, height: height, alignment: .bottomLeading)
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

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
