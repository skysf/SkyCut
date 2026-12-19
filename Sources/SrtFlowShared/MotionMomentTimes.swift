import Foundation

// MARK: - Where a code shot's moments fall on the timeline
//
// What it covers (docs/plans/2026-12-18-code-shots.md, section 5.3): which piece of a shot shows a moment, and the moment's
// timeline time, for a piece's plain values (its start on the timeline, the source range it plays, its speed). That covers
// trims, speed and splits; a freeze's hold is a still, and the piece after it keeps the record, shifted. A moment outside
// the piece (trimmed out) gets a time computed the same way, for "off by" and for ties that must know where it would be.
// What it doesn't: which pieces a shot has (the App's adapter), the tolerance (the App passes its linkage epsilon), ties.

/// One piece of a shot on the timeline, as plain values.
public struct MomentPiece: Equatable, Sendable {
    public var timelineStart: Double
    public var sourceStart: Double
    public var sourceDuration: Double
    /// Above 0.
    public var speed: Double

    public init(timelineStart: Double, sourceStart: Double, sourceDuration: Double, speed: Double) {
        self.timelineStart = timelineStart
        self.sourceStart = sourceStart
        self.sourceDuration = sourceDuration
        self.speed = speed
    }
}

public enum MotionMomentTimes {
    /// The timeline time of the page second `second` in `piece`: `timelineStart + (second − sourceStart) / speed`, also
    /// when the piece doesn't show it.
    public static func time(of second: Double, in piece: MomentPiece) -> Double {
        piece.timelineStart + (second - piece.sourceStart) / piece.speed
    }

    /// Whether the piece shows the page second: `sourceStart ≤ second < sourceStart + sourceDuration`, both ends moved down
    /// by `epsilon` (half-open: a split exactly at a moment gives it to the right piece, also with float noise either way).
    public static func shows(_ second: Double, in piece: MomentPiece, epsilon: Double) -> Bool {
        second >= piece.sourceStart - epsilon && second < piece.sourceStart + piece.sourceDuration - epsilon
    }

    /// A moment on the timeline: its name, its page second, its timeline time and whether this piece shows it.
    public struct Placed: Equatable, Sendable {
        public var name: String
        public var local: Double
        public var at: Double
        public var shown: Bool

        public init(name: String, local: Double, at: Double, shown: Bool) {
            self.name = name
            self.local = local
            self.at = at
            self.shown = shown
        }
    }

    /// Every moment of a shot in one piece, in the moments' order.
    public static func place(_ moments: [MotionMoment], in piece: MomentPiece, epsilon: Double) -> [Placed] {
        moments.map { Placed(name: $0.name, local: $0.time, at: time(of: $0.time, in: piece), shown: shows($0.time, in: piece, epsilon: epsilon)) }
    }
}
