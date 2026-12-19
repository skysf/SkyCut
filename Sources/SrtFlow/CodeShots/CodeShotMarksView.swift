import SwiftUI

// MARK: - Code-shot marks on timeline blocks (code-shots plan section 11)
//
// What it covers: a code shot's moment ticks and part seams drawn on its block (one Canvas for all of them: no view draws a
// moment), each tick named on hover by the block's own bubble (`names`, TooltipParts); and the small head on an item tied to a
// moment, «Tied to moment “shatter”» on hover (true with Linkage off too: the tie stays, only the following waits). A tick is
// a thin white line in a dark casing from below the name row to a head on the block's bottom edge; a follower carries the
// same head at the second tied to the moment, so an item on its moment sits right under (or over) the shot's tick. Both are
// drawn at their true second, clipped to the block (a moment at the very start shows half its head), and a tied second
// outside the item draws no head. A seam is a faint dashed line. They sit inside their block, before its gestures, so a
// press on them still selects, drags or splits the block. A name shows on a narrow place around its tick or head, kept
// inside the block: never over a neighbour's trim handle.
// Every view, hover target and AppKit anchor on a block is measured again at each step of a scroll, and every code shot has ticks: they are
// drawn and nothing else. Only a tied item's head has a hover target of its own: what lies under it, a sound's volume line, must not take the
// pointer there. On a clip it hangs its name from the block's anchor (docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md).
// What it doesn't: where they fall (CodeShotMarks.layout, MomentTieMark), what is tied (plan section 6), the block itself.

/// The ticks and seams of one code shot's block.
struct CodeShotMarksView: View {
    let layout: CodeShotMarks.Layout
    let width: Double
    let height: Double

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Canvas { context, size in
            PerfCounters.canvas(Self.self)
            let top = MomentHead.lineTop(height: size.height)
            for x in layout.seams { drawSeam(at: x, in: &context, height: size.height) }
            for tick in layout.ticks { drawTick(at: tick.x, top: top, in: &context, height: size.height) }
        }
        .allowsHitTesting(false)
        .frame(width: width, height: height)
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
}

extension CodeShotMarks.Layout {
    /// The ticks' names and where they show on a block of this size, for the block's own bubble: never under its trim handles (`edge`, their
    /// width), which keep the pointer. In the app's language when the bubble shows: a block is compared by value and may not be drawn again
    /// after a language switch.
    func names(on block: CGSize, edge: Double) -> [TooltipPart] {
        let top = MomentHead.lineTop(height: block.height)
        return ticks.compactMap { tick in
            let place = MomentHead.target(x: tick.x, top: top, width: block.width, height: block.height, edge: edge)
            return place.isEmpty ? nil : TooltipPart(tick.name, at: place) { Text(verbatim: String(format: L10n("Moment “%@”"), tick.name)) }
        }
    }
}

/// The head on an item tied to a code shot's moment, at the second tied to it, «Tied to moment “shatter”» on hover; nothing
/// when that second lies outside the item.
struct MomentTieMarkView: View {
    let mark: MomentTieMark
    let pps: Double
    let width: Double
    let height: Double
    /// The anchor of the block's own bubble, when it keeps one: the name hangs from it. An anchor of its own (an AppKit view) makes a head cost
    /// half as much again at every step of a scroll.
    var anchor: TooltipAnchorBox?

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
                let place = Color.clear.frame(width: target.width, height: target.height).contentShape(Rectangle())
                // Resolved when the bubble shows, in the app's language then (this block is compared by value and may not be
                // drawn again after a language switch).
                if let anchor {
                    place.onHover { hovered($0, from: anchor, over: target) }.offset(x: target.minX, y: target.minY)
                } else {
                    place.instantHelp("Tied to moment “\(mark.moment)”").offset(x: target.minX, y: target.minY)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    private func hovered(_ inside: Bool, from anchor: TooltipAnchorBox, over target: CGRect) {
        if inside {
            _ = InstantTooltipController.shared.show(label: Text("Tied to moment “\(mark.moment)”"), from: anchor, target: target,
                                                     pointer: NSEvent.mouseLocation)
        } else {
            InstantTooltipController.shared.hide(owner: anchor)
        }
    }
}

/// A moment's head: a small triangle pointing up from a block's bottom edge, white in a dark casing on any picture or fill.
struct MomentHead: Shape {
    static let size = CGSize(width: 8, height: 6)
    /// Half the width of the place around a tick or a head where its name shows.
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

    /// The place around `x` where its name shows, from `top` to the block's bottom, kept inside the block (never over a neighbour's trim
    /// handle) and `edge` points from its ends (its own handles). Empty when nothing of it is inside.
    static func target(x: Double, top: Double, width: Double, height: Double, edge: Double = 0) -> CGRect {
        let around = CGRect(x: x - hitHalfWidth, y: top, width: 2 * hitHalfWidth, height: max(1, height - top))
        let inside = around.intersection(CGRect(x: edge, y: 0, width: max(0, width - 2 * edge), height: height))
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
