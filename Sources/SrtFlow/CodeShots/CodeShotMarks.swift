import Foundation

// MARK: - What the timeline draws for code shots (code-shots plan section 11)
//
// What it covers: the values a timeline block draws for a code shot (a tick at each moment its piece shows, named on hover,
// and a faint line where one part of a part render meets the next) and for an item tied to a shot's moment (a small head at
// the second that follows it, «Follows “shatter”»), and where on the block they fall. Plain values, made from the block's own
// item alone: a block reads nothing else (docs/architecture/preview-perf-ratchet.md section 9).
// What it doesn't: which moments a page declares, how they are snapped, stored or followed (plan sections 5 and 6, the shared
// module), the drawing (CodeShotMarksView, MomentTieMarkView).
// Until the moments, recipes and ties are stored (plan commits 8 and 9) only the pictures (scripts/render-code-shots.sh) pass
// these values; from plan commit 12 the blocks make them from their clip, and the shown-moment rule below gives way to the
// shared module's (MotionMomentTimes, plan commit 3), so the rule stays written once.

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

    /// Where they fall on `clip`'s block, measured from its left edge at `pps` points a second: the moments its piece shows
    /// (from its source start, up to but not at its end) and the seams inside it.
    func layout(on clip: EditClip, pps: Double) -> Layout {
        let start = clip.sourceStart - Self.tolerance, end = clip.sourceStart + clip.sourceDuration - Self.tolerance
        func x(_ source: Double) -> Double { (clip.timelineTime(atSource: source) - clip.timelineStart) * pps }
        return Layout(
            ticks: moments.filter { $0.time >= start && $0.time < end }.map { Layout.Tick(x: x($0.time), name: $0.name) },
            seams: seams.filter { $0 > start + 2 * Self.tolerance && $0 < end }.map(x)
        )
    }

    /// Half a millisecond either way, as the plan's shown-moment rule allows (section 5.3).
    private static let tolerance = 0.0005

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
/// second that follows it (its anchor) lies.
struct MomentTieMark: Equatable, Sendable {
    var moment: String
    var offset: Double
}
