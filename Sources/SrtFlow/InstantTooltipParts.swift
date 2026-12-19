import AppKit
import SwiftUI

// MARK: - Names of the small places on one control (a code shot's moment ticks on its block)
//
// What it covers: a control whose bubble says something else over a few small places on it. The places are drawn, not views: the control is
// hovered as a whole (its own `instantHelp`), keeps them on its bubble's anchor (`TooltipAnchorBox.parts`, set by its body), and the timeline's
// one continuous hover says when the pointer moved (`VideoEditTimelineView.hoverPeek`). A hover target per place would be measured again at
// every step of a scroll (docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md).
// What it doesn't: the bubble itself and which of two controls keeps it (InstantTooltipController, TooltipTarget).

/// A named place on a control, measured from its top left; its label is made when the bubble shows.
struct TooltipPart {
    let frame: CGRect
    let label: () -> Text
}

/// Which place of the control under the pointer is named now. Entering a place takes the control's bubble; leaving it takes the bubble away and
/// doesn't bring the control's back, as between nested controls.
@MainActor
final class TooltipParts {
    static let shared = TooltipParts()

    private weak var control: TooltipAnchorBox?
    private var named: CGRect?

    /// The pointer came onto a control that can have named places (`TooltipAnchorBox.parts`, asked at each move: they may come and go under it).
    func entered(_ box: TooltipAnchorBox, at pointer: CGPoint = NSEvent.mouseLocation) {
        (control, named) = (box, nil)
        pointerMoved(to: pointer)
    }

    func left(_ box: TooltipAnchorBox) {
        guard control === box else { return }
        (control, named) = (nil, nil)
    }

    /// `pointer` is in screen coordinates. Nothing to do unless such a control is under it.
    func pointerMoved(to pointer: CGPoint = NSEvent.mouseLocation) {
        guard let control, let frame = control.screenFrame else { return }
        let tooltips = InstantTooltipController.shared
        // What lies over the control (a marker's cap, a tie's head) keeps its own bubble while the pointer is on it; a place is named again after.
        if let other = tooltips.shownFrame(besides: control) {
            named = nil
            if other.contains(pointer) { return }
        }
        let part = Self.place(under: pointer, on: frame, among: control.parts?() ?? [])
        guard part?.frame != named else { return }
        if let part {
            named = tooltips.show(label: part.label(), from: control, target: part.frame, pointer: pointer) ? part.frame : nil
        } else {
            named = nil
            tooltips.hide(owner: control)
        }
    }

    /// The place under `pointer` on a control at `frame`, both in screen coordinates (upwards); the last one drawn lies on top.
    static func place(under pointer: CGPoint, on frame: CGRect, among places: [TooltipPart]) -> TooltipPart? {
        let point = CGPoint(x: pointer.x - frame.minX, y: frame.maxY - pointer.y)
        return places.last { $0.frame.contains(point) }
    }
}
