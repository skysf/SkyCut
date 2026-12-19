import Foundation

// MARK: - A movie made of parts: drawing part of a shot, and drawing a composite again
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 7.3–7.7): what SkyCut asks for when only some frames are drawn now and
// the others are kept, sample for sample, from a movie that is already there (a range render), or when a composite is drawn
// again encode by encode from its recipe (recovery, Render Again); what the helper answers (what it may claim, 7.4) and why
// it refuses a part render (the reasons SkyCut turns into "render the whole shot").
// Does not own: the recipe's rules (SrtFlowShared's `MotionRecipe`), drawing or joining (the helper's `CompositeRun`,
// `MovieJoin`), the record and its key (SkyCut).

/// One page that draws frames of a composite.
public struct WebMotionSource: Codable, Equatable, Sendable {
    public var html: String
    /// A JSON object (`MOTION_PARAMS`).
    public var parametersJSON: String

    public init(html: String, parametersJSON: String) {
        self.html = html
        self.parametersJSON = parametersJSON
    }
}

/// One encode drawn now: its source, its first frame (fed first and marked when the movie has alpha, also when the movie no
/// longer shows it: then it is drawn as a lead-in and not kept) and the movie's frames it gives, in order.
public struct WebMotionEncodePlan: Codable, Equatable, Sendable {
    /// 0 = the request's own page; 1… = `WebMotionComposite.earlier`.
    public var source: Int
    public var firstFrame: Int
    public var frames: [Range<Int>]

    public init(source: Int, firstFrame: Int, frames: [Range<Int>]) {
        self.source = source
        self.firstFrame = firstFrame
        self.frames = frames
    }
}

/// The movie a range render keeps frames of, as its bound receipt describes it.
public struct WebMotionBase: Codable, Equatable, Sendable {
    public var path: String
    /// Checked before a sample is copied and again after the join: a replaced base refuses the render.
    public var file: WebMotionFileIdentity
    /// The base movie's SHA-256 (its receipt's): named in the result, so the key of a composite says what it was made from.
    public var sha256: String
    /// The base's receipt: the drawn frames' hashes (the seams are compared with them), its empty frames and its moments.
    public var frameHashes: [String]
    public var blankFrames: [Int]
    public var moments: [WebMotionMoment]
    /// Its receipt's see-through frames (nil when the receipt has no such record: the composite's transparency is then unmeasured).
    public var seeThroughFrames: [Int]?

    public init(path: String, file: WebMotionFileIdentity, sha256: String, frameHashes: [String], blankFrames: [Int],
                moments: [WebMotionMoment], seeThroughFrames: [Int]? = nil) {
        self.path = path
        self.file = file
        self.sha256 = sha256
        self.frameHashes = frameHashes
        self.blankFrames = blankFrames
        self.moments = moments
        self.seeThroughFrames = seeThroughFrames
    }
}

public struct WebMotionComposite: Codable, Equatable, Sendable {
    /// The earlier pages, newest first (source 1, 2, …).
    public var earlier: [WebMotionSource]
    /// What is drawn now. Every other frame is copied from `base`.
    public var encodes: [WebMotionEncodePlan]
    /// The kept movie; nil when every frame is drawn (recovery of a composite).
    public var base: WebMotionBase?
    /// The movie's format and whether it has alpha, as recorded: required without a base, checked against the base with one.
    public var format: WebMotionMovieFormat?
    public var hasAlpha: Bool?

    public init(earlier: [WebMotionSource] = [], encodes: [WebMotionEncodePlan], base: WebMotionBase?,
                format: WebMotionMovieFormat? = nil, hasAlpha: Bool? = nil) {
        self.earlier = earlier
        self.encodes = encodes
        self.base = base
        self.format = format
        self.hasAlpha = hasAlpha
    }
}

/// What a composite render may claim (section 7.4), and what it was made of.
public struct WebMotionPartReport: Codable, Equatable, Sendable {
    /// The movie's frames drawn now, in order.
    public var drawn: [Range<Int>]
    /// Each encode's first frame, as drawn now (marked when the movie has alpha).
    public var firstFrames: [Int]
    /// The kept frames' samples were compared with the base's after the join, every byte equal ("kept byte for byte"); nil
    /// when no frame was kept.
    public var keptByteForByte: Bool?
    /// Frames decoded on both sides of the joins and found exactly as in the movie each came from ("seams checked at N frames").
    public var seamFramesDecoded: Int
    /// Kept frames drawn again by the new page next to each drawn run and found as the base's receipt says.
    public var seamFramesDrawn: Int
    /// The base movie's SHA-256, when frames were kept.
    public var base: String?

    public init(drawn: [Range<Int>], firstFrames: [Int], keptByteForByte: Bool?, seamFramesDecoded: Int, seamFramesDrawn: Int,
                base: String?) {
        self.drawn = drawn
        self.firstFrames = firstFrames
        self.keptByteForByte = keptByteForByte
        self.seamFramesDecoded = seamFramesDecoded
        self.seamFramesDrawn = seamFramesDrawn
        self.base = base
    }
}

/// Why part of a shot can't be drawn this way: SkyCut answers with the reason and says to render the whole shot.
public struct WebMotionPartRefusal: Codable, Equatable, Sendable, Error {
    public enum Reason: String, Codable, Sendable {
        /// A kept frame next to the range draws differently with the new page.
        case seamsDiffer = "seams_differ"
        /// A see-through frame into a movie without alpha.
        case seeThrough = "see_through"
        /// The new encode's format description isn't the kept movie's: no single movie can hold both.
        case formatDiffers = "format_differs"
        /// The kept movie isn't the one the request named (replaced, changed, or not what its receipt says).
        case baseChanged = "base_changed"
        /// A kept sample came out other than it went in, or a frame at a join decodes differently.
        case joinFailed = "join_failed"
        /// The kept frames and the new page both have a moment of one name.
        case momentTwice = "moment_twice"
    }

    public var reason: Reason
    public var message: String
    /// The page second it concerns, if one.
    public var time: Double?

    public init(reason: Reason, message: String, time: Double? = nil) {
        self.reason = reason
        self.message = message
        self.time = time
    }
}
