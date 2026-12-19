import Foundation

// MARK: - Code shots and what is tied to them, as a snapshot holds them (code-shots plan section 9)
//
// What it covers: the plain values the App's adapter adds to a snapshot for its code shots (web-motion clips): each shot's piece
// with its moments and its page's hit where this piece puts them, the movie it plays (its key, where it was drawn, how, and for a part
// render whose receipt proves it the movie it kept frames of and the frames it drew), every item tied to a moment with its anchor and
// where that sits, the clips no track holds (they are still there), every heard voice, and the Linkage switch. Every value arrives measured, mapped and proven (the App's
// `MotionMomentTimes` call, its voice rule, its movies' receipts): this module only compares (EditMoments). A snapshot without code
// shots or ties has none of them.
// What it doesn't: the comparison (EditMoments), the rest of the snapshot (EditSnapshot).

/// One code shot's piece on the timeline.
public struct SnapshotShot: Codable, Equatable, Sendable {
    /// The clip's id.
    public var id: String
    /// What a person calls its track (V1, V2…).
    public var track: String
    /// Its piece: timeline seconds, and the page seconds it starts at and per timeline second.
    public var start: Double
    public var end: Double
    public var sourceStart: Double
    public var speed: Double
    /// The page and its parameters (the piece's asset identity): another page is a render of something else, the same page under
    /// another movie is the same shot drawn again.
    public var page: String
    /// The movie's key (the render's fingerprint: page, versions, fonts, method, recipe); nil when the clip records none.
    public var movie: String?
    /// Where the movie was drawn: the renderer, the macOS build and WebKit it records.
    public var environment: String
    /// Its moments in the page's order; nil when the movie knows none (rendered before code shots): unknown, never "none".
    public var moments: [SnapshotMoment]?
    /// Its page's hit (the record's own time, which a page never declares): ties name it `hit`, as they name a moment. nil when it has
    /// none, or when the movie knows no moments (what ties can't name either).
    public var hit: SnapshotMoment?
    /// How it was drawn, for a page that names its methods.
    public var method: SnapshotMethod?
    /// What its movie's receipt proves of a part render (kept frames byte for byte the base's); nil when nothing is proven.
    public var composite: SnapshotComposite?
    /// The SHA-256 of the movie this piece played, proven by its receipt for the very file this side was taken with; nil otherwise
    /// (only the side a part render may have kept frames of needs it).
    public var movieDigest: String?

    public init(id: String, track: String, start: Double, end: Double, sourceStart: Double, speed: Double = 1, page: String,
                movie: String? = nil, environment: String = "", moments: [SnapshotMoment]? = nil, hit: SnapshotMoment? = nil,
                method: SnapshotMethod? = nil, composite: SnapshotComposite? = nil, movieDigest: String? = nil) {
        self.id = id
        self.track = track
        self.start = start
        self.end = end
        self.sourceStart = sourceStart
        self.speed = speed
        self.page = page
        self.movie = movie
        self.environment = environment
        self.moments = moments
        self.hit = hit
        self.method = method
        self.composite = composite
        self.movieDigest = movieDigest
    }

    /// Page seconds the piece shows: `sourceStart ..< sourceStart + (end − start) × speed`.
    public var sourceEnd: Double { sourceStart + (end - start) * speed }
    /// The timeline second the page's own 0 s would be at: two pieces of one shot cut apart share it.
    var anchor: Double { start - sourceStart / max(speed, 1e-9) }
    /// Whether the piece has a page second (half-open, as splits give it to the right one).
    func holds(_ second: Double) -> Bool { second >= sourceStart - 1e-6 && second < sourceEnd - 1e-6 }
    /// Page second → timeline second, through this piece.
    func timelineTime(atSource second: Double) -> Double { start + (second - sourceStart) / max(speed, 1e-9) }
}

/// One of a shot's moments in one piece.
public struct SnapshotMoment: Codable, Equatable, Sendable {
    public var name: String
    /// Seconds into the page, on the frame its render drew it.
    public var local: Double
    /// Its timeline time through the piece's mapping, also when the piece doesn't show it.
    public var at: Double
    /// Whether the piece shows it.
    public var shown: Bool

    public init(name: String, local: Double, at: Double, shown: Bool) {
        self.name = name
        self.local = local
        self.at = at
        self.shown = shown
    }
}

/// The method a shot's movie was drawn with, and the one its page wanted most.
public struct SnapshotMethod: Codable, Equatable, Sendable {
    public var used: String
    public var wanted: String
    /// What the render recorded about why not the wanted one (for the AI).
    public var why: String?

    public init(used: String, wanted: String, why: String? = nil) {
        self.used = used
        self.wanted = wanted
        self.why = why
    }

    /// Drawn with a simpler method than its page asks for.
    public var steppedDown: Bool { used != wanted }
}

/// A part render, as its movie's receipt proves it: every frame it didn't draw is byte for byte the base movie's.
public struct SnapshotComposite: Codable, Equatable, Sendable {
    /// The SHA-256 of the movie it kept frames of.
    public var base: String
    /// The page seconds it drew.
    public var redrawn: [SourceSpan]
    /// The page seconds the movie has: a transition that shows more holds its first or last frame (nil: not known).
    public var length: Double?

    public init(base: String, redrawn: [SourceSpan], length: Double? = nil) {
        (self.base, self.redrawn, self.length) = (base, redrawn, length)
    }
}

/// An item tied to a code shot's moment.
public struct SnapshotTie: Codable, Equatable, Sendable {
    /// The item's id and what it is: clip, text, shape, filter or subtitle.
    public var item: String
    public var kind: String
    /// The shot's clip and the moment's name.
    public var shot: String
    public var moment: String
    /// Its anchor sits on the moment's time plus this.
    public var offset: Double
    /// The item's own second tied to the moment: a clip's media second (as its piece's source range counts them), else seconds from the
    /// item's start (nil: not known).
    public var anchor: Double?
    /// Where its anchor sits on the timeline; nil when the anchor isn't inside the item any more.
    public var anchorAt: Double?
    /// Its span on the timeline.
    public var start: Double
    public var end: Double
    /// A heard voice: following never lands it over another heard voice.
    public var voice: Bool
    /// What moves with it when it follows: a tied line's translations, a tied narration's own lines and their translations.
    public var followers: [SnapshotFollower]

    public init(item: String, kind: String, shot: String, moment: String, offset: Double, anchor: Double? = nil, anchorAt: Double?,
                start: Double, end: Double, voice: Bool = false, followers: [SnapshotFollower] = []) {
        self.item = item
        self.kind = kind
        self.shot = shot
        self.moment = moment
        self.offset = offset
        self.anchor = anchor
        self.anchorAt = anchorAt
        self.start = start
        self.end = end
        self.voice = voice
        self.followers = followers
    }
}

/// Something that moves with a tied item (its kind as the items' changes name it: subtitle, translation).
public struct SnapshotFollower: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String

    public init(id: String, kind: String) {
        self.id = id
        self.kind = kind
    }
}

/// A clip that is on the timeline and on none of the snapshot's tracks: where it is and the media seconds it would play.
public struct SnapshotPlace: Codable, Equatable, Sendable {
    public var id: String
    public var asset: String
    public var start: Double
    public var end: Double
    public var sourceStart: Double
    public var speed: Double

    public init(id: String, asset: String, start: Double, end: Double, sourceStart: Double, speed: Double = 1) {
        (self.id, self.asset, self.start, self.end, self.sourceStart, self.speed) = (id, asset, start, end, sourceStart, speed)
    }
}

/// A heard voice clip's span (the linkage's own rule decides what is one).
public struct SnapshotVoice: Codable, Equatable, Sendable {
    public var id: String
    public var start: Double
    public var end: Double

    public init(id: String, start: Double, end: Double) {
        self.id = id
        self.start = start
        self.end = end
    }
}
