import Foundation

// MARK: - The numbers a receipt compares with, and how each pipeline judges a small gap
//
// What it covers: the tolerances of docs/plans/2026-12-17-edit-receipt.md section 4.6 as one value (`EditTolerances`), and
// `SeamRule`, which says whether two pieces with a small gap between them play as one seam or leave a gap.
// What it doesn't: where the values come from. Each rule lives once, in the App (the linkage epsilon
// `TimelineLinkage.epsilon`, the seam tolerance `TimelineState.mainGapTolerance`, the voice change's `VoiceChangeLanding.slack`),
// and the App's adapter passes it in. This module only applies them, so it never holds a second copy of a rule.

/// The tolerances one receipt uses. The App fills the values that mirror its own rules (`EditTolerances.app`).
public struct EditTolerances: Codable, Equatable, Sendable {
    /// Source ranges, anchors and offsets equal within this many seconds (the linkage epsilon).
    public var epsilon: Double
    /// A replacing sound counts as covering a picture's span when its ends are within this many seconds (the voice change's slack).
    public var replacementSlack: Double
    /// A hard edge is a click hint when either side is louder than this (dBFS) in `clickWindow` next to it (section 4.5).
    public var clickLineDB: Double
    /// How much sound next to an edge the click hint reads (seconds).
    public var clickWindow: Double
    /// A spot runs this long before and after what it shows (seconds).
    public var spotPadding: Double
    /// How many spots a receipt lists; it counts the rest.
    public var maxSpots: Int
    /// Lost or added words further apart than this (seconds) start a new passage.
    public var passageGap: Double
    /// How far around a new cut's side (source seconds, each way) the word index must cover for its words to be known.
    public var edgeReach: Double
    /// How far a fix may move a cut (media seconds): the cut judge's own reach (the App passes `AISpeechCuts.maxShift`).
    public var fixReach: Double
    /// The fade a click fix puts on a hard edge (timeline seconds), before the audio-fade clamp shortens it on a short clip.
    public var clickFade: Double

    public init(epsilon: Double, replacementSlack: Double, clickLineDB: Double = -45, clickWindow: Double = 0.005,
                spotPadding: Double = 1, maxSpots: Int = 12, passageGap: Double = 1, edgeReach: Double = 1,
                fixReach: Double = 0.3, clickFade: Double = 0.01) {
        self.epsilon = epsilon
        self.replacementSlack = replacementSlack
        self.clickLineDB = clickLineDB
        self.clickWindow = clickWindow
        self.spotPadding = spotPadding
        self.maxSpots = maxSpots
        self.passageGap = passageGap
        self.edgeReach = edgeReach
        self.fixReach = fixReach
        self.clickFade = clickFade
    }

    /// Where a jump to something at `time` lands: a spot's padding before it (never before the film's start), so Play shows it
    /// coming (the person's rows: EditReceiptRows).
    public func landing(before time: Double) -> Double { max(0, time - spotPadding) }
}

/// How one pipeline judges a gap between two pieces on a track (section 4.5). The export starts a gap only past the tolerance
/// (`>`: a gap of exactly the tolerance still plays as a seam); the audio engine joins only below it (`<`: exactly the
/// tolerance is a gap). Pieces that touch or overlap (a transition) always make a seam.
public struct SeamRule: Codable, Equatable, Hashable, Sendable {
    /// Gaps up to (or below) this many seconds still make a seam.
    public var tolerance: Double
    /// true: a gap of exactly `tolerance` is a seam (the export's `>`); false: it is a gap (the engine's `<`).
    public var inclusive: Bool

    public init(tolerance: Double, inclusive: Bool) {
        self.tolerance = tolerance
        self.inclusive = inclusive
    }

    /// Only touching or overlapping pieces make a seam (a track without a seam tolerance).
    public static let touching = SeamRule(tolerance: 0, inclusive: true)

    /// Floating-point noise in a position: pieces this close touch.
    public static let touchingNoise = 1e-6

    /// Whether a gap of `gap` seconds (next start minus previous end; negative when they overlap) plays as one seam.
    public func isSeam(gap: Double) -> Bool {
        if gap <= Self.touchingNoise { return true }
        return inclusive ? gap <= tolerance : gap < tolerance
    }
}
