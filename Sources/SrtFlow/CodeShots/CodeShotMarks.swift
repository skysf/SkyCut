import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - What the timeline draws for code shots (code-shots plan section 11)
//
// What it covers: the values a timeline block draws for a code shot (a tick at each moment its piece shows, named on hover,
// and a faint line where one part of a part render meets the next) and for an item tied to a shot's moment (a small head at
// the second tied to it, «Tied to moment “shatter”»), and where on the block they fall. Made from the block's own item alone:
// the clip's recorded moments and recipe, the item's tie; a block reads nothing else
// (docs/architecture/preview-perf-ratchet.md section 9). Which moments a piece shows and where: SrtFlowShared's
// `MotionMomentTimes` with the linkage epsilon, the one rule the receipt and get_timeline use too.
// What it doesn't: which moments a page declares, how they are snapped, stored or followed (plan sections 5 and 6, the shared
// module), the drawing (CodeShotMarksView, MomentTieMarkView).

/// A code shot's moments and part seams, in the page's own seconds (the clip's source seconds).
struct CodeShotMarks: Equatable, Sendable {
    struct Moment: Equatable, Sendable {
        /// As the page names it.
        var name: String
        /// Seconds into the page, on the frame the render drew it.
        var time: Double
    }

    var moments: [Moment] = []
    /// Where one part of the movie meets the next (a part render's segment boundaries), seconds into the page.
    var seams: [Double] = []

    var isEmpty: Bool { moments.isEmpty && seams.isEmpty }

    /// A code shot's marks as its clip records them: its movie's moments (`provenance.moments`) and, for a shot drawn in parts,
    /// where one part meets the next (its recipe's part boundaries on the movie's grid); nil without either.
    init?(clip: EditClip) {
        guard let record = clip.webMotion else { return nil }
        let moments = (record.provenance?.moments ?? []).map { Moment(name: $0.name, time: $0.time) }
        let seams = record.parts.map { parts in record.fps > 0 ? parts.parts.dropFirst().map { Double($0.start) / Double(record.fps) } : [] } ?? []
        guard !moments.isEmpty || !seams.isEmpty else { return nil }
        self.init(moments: moments, seams: seams)
    }

    init(moments: [Moment] = [], seams: [Double] = []) {
        self.moments = moments
        self.seams = seams
    }

    /// Where they fall on `clip`'s block, measured from its left edge at `pps` points a second: the moments its piece shows
    /// (`MotionMomentTimes.shows`: from its source start, up to but not at its end) and the seams inside it.
    func layout(on clip: EditClip, pps: Double) -> Layout {
        let piece = MomentPiece(timelineStart: clip.timelineStart, sourceStart: clip.sourceStart, sourceDuration: clip.sourceDuration,
                                speed: max(clip.speed, 1e-9))
        let epsilon = TimelineLinkage.epsilon
        func x(_ source: Double) -> Double { (MotionMomentTimes.time(of: source, in: piece) - clip.timelineStart) * pps }
        return Layout(
            ticks: moments.filter { MotionMomentTimes.shows($0.time, in: piece, epsilon: epsilon) }.map { Layout.Tick(x: x($0.time), name: $0.name) },
            seams: seams.filter { $0 > clip.sourceStart + epsilon && $0 < clip.sourceStart + clip.sourceDuration - epsilon }.map(x)
        )
    }

    /// Points from the block's left edge.
    struct Layout: Equatable, Sendable {
        struct Tick: Equatable, Sendable {
            var x: Double
            var name: String
        }

        var ticks: [Tick]
        var seams: [Double]
    }
}

/// An item tied to a code shot's moment: the moment's name, and how many timeline seconds after the item's own start the
/// second tied to it (its anchor) lies.
struct MomentTieMark: Equatable, Sendable {
    var moment: String
    var offset: Double

    init(moment: String, offset: Double) {
        self.moment = moment
        self.offset = offset
    }

    /// A clip's tie: its anchor is a source second, so it lies `(anchor − sourceStart) / speed` after the clip's start.
    init?(clip: EditClip) {
        guard let tie = clip.momentTie else { return nil }
        self.init(moment: tie.moment, offset: (tie.anchor - clip.sourceStart) / max(clip.speed, 1e-9))
    }

    /// A text's, shape's, filter's or line's tie: its anchor is seconds from the item's start.
    init?(tie: MomentTie?) {
        guard let tie else { return nil }
        self.init(moment: tie.moment, offset: tie.anchor)
    }
}
