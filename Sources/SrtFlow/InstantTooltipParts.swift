import AppKit
import SwiftUI

// MARK: - Names of the small places on one control (a code shot's moment ticks on its block)
//
// What it covers: a control whose bubble says something else over a few small places on it. The places are drawn, not views: the control is
// hovered as a whole (its own `instantHelp`), its body says which it has now (`drew`, kept on its bubble's anchor), and the timeline's one
// continuous hover says when the pointer moved (`VideoEditTimelineView.hoverPeek`). A hover target per place would be measured again at
// every step of a scroll (docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md).
// What it doesn't: the bubble itself and which of two controls keeps it (InstantTooltipController, TooltipTarget).

/// A named place on a control, measured from its top left; its label is made when the bubble shows.
struct TooltipPart {
    /// What it is and where: the same name elsewhere is the same place moved, another name in the same spot is another place.
    struct Place: Equatable {
        let name: String
        let frame: CGRect
    }

    let place: Place
    let label: () -> Text

    init(_ name: String, at frame: CGRect, label: @escaping () -> Text) {
        (place, self.label) = (Place(name: name, frame: frame), label)
    }

    var frame: CGRect { place.frame }
}

/// Which place of the control under the pointer is named, and what a move of the pointer or a new layout means for the bubble: values only.
struct NamedPlace {
    enum Step: Equatable { case nothing, show, hide }

    /// The one whose name shows, or showed until a click, a key or a scroll sent it away.
    private(set) var place: TooltipPart.Place?

    /// `under`: the place under the pointer now. `isUp`: whether the control's bubble is up.
    mutating func step(to under: TooltipPart.Place?, isUp: Bool) -> Step {
        guard under != place else { return .nothing }
        guard let under else { place = nil; return .hide }
        // The same place laid out anew (a zoom): its name goes along with it; one that was sent away stays away.
        if under.name == place?.name, !isUp { place = under; return .nothing }
        return .show
    }

    /// What came of showing `under`. A name that couldn't take the bubble leaves the one before named: leaving that takes its bubble away.
    mutating func showed(_ under: TooltipPart.Place, _ isUp: Bool) { if isUp { place = under } }

    mutating func forget() { place = nil }
}

/// The names of the control under the pointer. Entering a place takes the control's bubble; leaving it takes the bubble away and doesn't bring
/// the control's back, as between nested controls.
@MainActor
final class TooltipParts {
    static let shared = TooltipParts()

    private weak var control: TooltipAnchorBox?
    private var named = NamedPlace()
    /// Runs what it is given once the layout being made is in place.
    private let later: (@escaping @MainActor () -> Void) -> Void
    private var looksAgain = false

    init(later: @escaping (@escaping @MainActor () -> Void) -> Void = { work in DispatchQueue.main.async { MainActor.assumeIsolated(work) } }) {
        self.later = later
    }

    /// `box`'s control is drawn with these places now (its body says so every time, with none too). Under the pointer they may have changed their
    /// names, moved, come or gone: they are looked at again without waiting for it to move.
    func drew(_ places: @escaping () -> [TooltipPart], on box: TooltipAnchorBox) {
        box.parts = places
        guard control === box, !looksAgain else { return }
        looksAgain = true
        later { [weak self] in
            guard let self else { return }
            looksAgain = false
            if Self.isHovered(control) { pointerMoved() }
        }
    }

    /// Whether the pointer rests on the control as hover has it: the app in front, no button down, no other window over this one. An edit may
    /// come while the person works elsewhere, and nothing pops up then.
    private static func isHovered(_ box: TooltipAnchorBox?) -> Bool {
        guard let window = box?.view?.window, NSApplication.shared.isActive, NSEvent.pressedMouseButtons == 0 else { return false }
        return NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    /// The pointer came onto a control that can have named places.
    func entered(_ box: TooltipAnchorBox, at pointer: CGPoint = NSEvent.mouseLocation) {
        control = box
        named.forget()
        pointerMoved(to: pointer)
    }

    func left(_ box: TooltipAnchorBox) {
        guard control === box else { return }
        control = nil
        named.forget()
    }

    /// `pointer` is in screen coordinates. Nothing to do unless such a control is under it.
    func pointerMoved(to pointer: CGPoint = NSEvent.mouseLocation) {
        guard let control, let frame = control.screenFrame else { return }
        let tooltips = InstantTooltipController.shared
        // What lies over the control (a marker's cap) keeps its own bubble while the pointer is on it; a place is named again after.
        if let other = tooltips.shownFrame(besides: control) {
            named.forget()
            if other.contains(pointer) { return }
        }
        let part = Self.place(under: pointer, on: frame, among: control.parts?() ?? [])
        switch named.step(to: part?.place, isUp: tooltips.isShowing(control)) {
        case .nothing: break
        case .show:
            guard let part else { break }
            named.showed(part.place, tooltips.show(label: part.label(), from: control, target: part.frame, pointer: pointer))
        case .hide: tooltips.hide(owner: control)
        }
    }

    /// The place under `pointer` on a control at `frame`, both in screen coordinates (upwards); the last one drawn lies on top.
    static func place(under pointer: CGPoint, on frame: CGRect, among places: [TooltipPart]) -> TooltipPart? {
        let point = CGPoint(x: pointer.x - frame.minX, y: frame.maxY - pointer.y)
        return places.last { $0.frame.contains(point) }
    }
}
