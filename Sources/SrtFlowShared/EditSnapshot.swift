import Foundation

// MARK: - A timeline as plain values: what a receipt compares (docs/plans/2026-12-17-edit-receipt.md section 4.1)
//
// What it covers: the snapshot the App's adapter builds from a timeline. The whole film's output properties; every track's
// pieces (picture from the render copy, sound from the audio engine's own list of what plays, each with its effective
// level); both subtitle tracks and the other items (texts, shapes, filters) in canonical form; code shots, what is tied to
// their moments and every heard voice (EditSnapshotShots). Every value is already measured, frame-aligned and canonical when
// it arrives: this module only compares.
// What it doesn't: building it (the App's EditSnapshotAdapter), runs (EditRuns), matching (EditRunMatch).

/// One timeline, as plain values.
public struct EditSnapshot: Codable, Equatable, Sendable {
    public var output: SnapshotOutput
    /// Picture tracks (V1, V2…) and sound tracks (the engine's main, V2…, A1…), in layer order within each kind.
    public var tracks: [SnapshotTrack]
    /// The subtitle cues of both tracks (only the original's are checked against the words heard).
    public var subtitles: [SnapshotCue]
    /// Texts, shapes and filters.
    public var items: [SnapshotItem]
    /// Pairs SkyCut knows to be in step at another offset than this timeline holds (EditPairs): a "before" read drifted.
    public var inStep: [PairInStep] = []
    /// The clips no track above holds, since nothing of them is shown or heard (a muted sound, a sound on a hidden lane): still on the
    /// timeline, so never read as gone (EditMomentItems).
    public var silent: [SnapshotPlace] = []
    /// Code shots' pieces with their moments, the items tied to them and every heard voice (EditSnapshotShots); empty without
    /// code shots or ties.
    public var shots: [SnapshotShot] = []
    public var ties: [SnapshotTie] = []
    public var voices: [SnapshotVoice] = []
    /// The Linkage switch as this timeline was taken (nil: not known), for why a tied item didn't follow.
    public var linkage: Bool?

    public init(output: SnapshotOutput, tracks: [SnapshotTrack], subtitles: [SnapshotCue] = [], items: [SnapshotItem] = []) {
        self.output = output
        self.tracks = tracks
        self.subtitles = subtitles
        self.items = items
    }

    public func track(_ id: String) -> SnapshotTrack? { tracks.first { $0.id == id } }
}

/// The whole film's properties (section 3, "Output").
public struct SnapshotOutput: Codable, Equatable, Sendable {
    /// The canvas, as the App describes it (shape and size).
    public var canvas: String
    public var frameRate: Double
    /// The film's length in seconds, the explicit ending included.
    public var length: Double
    /// The explicit black ending (seconds of timeline the film runs to at least); 0 when it follows the content.
    public var ending: Double
    /// The master fader (linear; 0 = muted).
    public var masterVolume: Double
    /// Every timeline lane in layer order (V1, V2…, A1…).
    public var lanes: [SnapshotLane]
    /// Everything else drawn on the whole film, by name, in canonical form: the subtitles' visibility, layout, style and
    /// highlight (`subtitle_visible`, `translation_layout`…). A name on one side only changed too.
    public var properties: [String: String]

    public init(canvas: String, frameRate: Double, length: Double, ending: Double = 0, masterVolume: Double = 1,
                lanes: [SnapshotLane] = [], properties: [String: String] = [:]) {
        self.canvas = canvas
        self.frameRate = frameRate
        self.length = length
        self.ending = ending
        self.masterVolume = masterVolume
        self.lanes = lanes
        self.properties = properties
    }
}

/// One timeline lane's own switches: its fader and whether it is hidden.
public struct SnapshotLane: Codable, Equatable, Sendable {
    /// "main" for V1, the lane's id otherwise.
    public var lane: String
    /// What a person calls it: V1, V2, A1.
    public var name: String
    /// Linear; 0 silences it.
    public var fader: Double
    public var hidden: Bool

    public init(lane: String, name: String, fader: Double = 1, hidden: Bool = false) {
        self.lane = lane
        self.name = name
        self.fader = fader
        self.hidden = hidden
    }
}

/// One track: a picture track or a sound track.
public struct SnapshotTrack: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case picture, sound
    }

    public var kind: Kind
    /// The timeline lane it belongs to ("main" for V1, a lane's id otherwise): link relations count lanes.
    public var lane: String
    /// What a person calls it (V1, V2, A1).
    public var name: String
    /// How this track's pipeline judges a small gap between two pieces.
    public var seam: SeamRule
    /// In timeline order.
    public var pieces: [SnapshotPiece]

    public init(kind: Kind, lane: String, name: String, seam: SeamRule = .touching, pieces: [SnapshotPiece]) {
        self.kind = kind
        self.lane = lane
        self.name = name
        self.seam = seam
        self.pieces = pieces
    }

    /// Unique within a snapshot and stable across rounds.
    public var id: String { "\(kind.rawValue):\(lane)" }
}

/// One clip as it plays (sound) or shows (picture) on one track.
public struct SnapshotPiece: Codable, Equatable, Sendable {
    /// The clip's id.
    public var id: String
    /// The media's content identity, never its path: a relink or rename is not a change.
    public var asset: String
    /// false when the identity could not be proven (no content hash yet, the file is gone): compared by path, and said so.
    public var assetProven: Bool
    /// Where the media is now: the coordinates for `transcribe` and for a person.
    public var file: String
    /// Timeline seconds where it starts and ends playing or showing.
    public var start: Double
    public var end: Double
    /// The media's own seconds at `start` (an upscaled clip's are its original's).
    public var sourceStart: Double
    /// Media seconds per timeline second.
    public var speed: Double
    /// Everything else about the clip that changes what plays or shows, in canonical form: compared for equality only.
    public var settings: String
    /// Fades and transitions at its two ends.
    public var head: SnapshotEdge
    public var tail: SnapshotEdge
    /// The clip's link group as stored (relations between pieces count, not this id: splits make new ones).
    public var link: String?
    /// Sound: its effective linear gain at its loudest (master × track × clip; 0 = not heard). Picture: 1 shown, 0 hidden.
    public var level: Double
    /// The clip's media has no picture (an audio-only clip).
    public var isAudioOnly: Bool
    /// Picture: the material's frame rate, when known.
    public var frameRate: Double?
    /// The clip's own source window as the person set it, before transition handles widen what renders (nil: the same as
    /// what plays). A run whose rendered range changed while this did not was changed by its neighbour's transition.
    public var ownSource: SourceSpan?
    /// What the sound is (voice, music, effects, ambience, object, camera, other; nil: not known), as the App's delivery
    /// checks name it. Music, effects, ambience and objects carry no words: without word data they don't stop a subtitle
    /// from being checked, and nothing of them is transcribed.
    public var role: String?
    /// How long the media is, in the identity's seconds (nil: not known): nothing past it is asked for.
    public var mediaEnd: Double?

    public init(id: String, asset: String, assetProven: Bool = true, file: String, start: Double, end: Double,
                sourceStart: Double, speed: Double = 1, settings: String = "", head: SnapshotEdge = .hard,
                tail: SnapshotEdge = .hard, link: String? = nil, level: Double = 1, isAudioOnly: Bool = false,
                frameRate: Double? = nil, ownSource: SourceSpan? = nil, role: String? = nil, mediaEnd: Double? = nil) {
        self.id = id
        self.asset = asset
        self.assetProven = assetProven
        self.file = file
        self.start = start
        self.end = end
        self.sourceStart = sourceStart
        self.speed = speed
        self.settings = settings
        self.head = head
        self.tail = tail
        self.link = link
        self.level = level
        self.isAudioOnly = isAudioOnly
        self.frameRate = frameRate
        self.ownSource = ownSource
        self.role = role
        self.mediaEnd = mediaEnd
    }

    /// The media's own seconds at `end`.
    public var sourceEnd: Double { sourceStart + (end - start) * speed }
    var ownSourceStart: Double { ownSource?.start ?? sourceStart }
    var ownSourceEnd: Double { ownSource?.end ?? sourceEnd }
}

/// A stretch of seconds: of the timeline, or of one media file (`[start, end)`).
public struct SourceSpan: Codable, Equatable, Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { max(0, end - start) }
    public func contains(_ time: Double) -> Bool { time >= start && time < end }
    public func overlaps(_ other: SourceSpan) -> Bool { start < other.end && other.start < end }
}

/// What happens at one end of a piece: a fade, a transition overlap and its kind, and an entrance or exit animation, in
/// timeline seconds. Neutral when there is none of them.
public struct SnapshotEdge: Codable, Equatable, Hashable, Sendable {
    public var fade: Double
    public var transition: Double
    /// The transition's kind (a dissolve, a wipe…), "" without one: another kind of the same length is a change.
    public var kind: String
    /// The entrance (at a head) or exit (at a tail) animation and its intensity, "" without one. It belongs to its end like a
    /// fade: a split leaves it there, so the join stays neutral.
    public var effect: String

    public init(fade: Double = 0, transition: Double = 0, kind: String = "", effect: String = "") {
        self.fade = fade
        self.transition = transition
        self.kind = kind
        self.effect = effect
    }

    public static let hard = SnapshotEdge()

    /// No fade, no transition, no animation: a join here sounds and looks like no join at all.
    public var isNeutral: Bool { fade <= 1e-9 && transition <= 1e-9 && effect.isEmpty }
}

/// One subtitle cue, on the original track or the translation track.
public struct SnapshotCue: Codable, Equatable, Sendable {
    public enum Track: String, Codable, Sendable {
        case original, translation
    }

    public var track: Track
    public var id: String
    public var start: Double
    public var end: Double
    public var text: String
    /// Hidden on its own (V): not drawn.
    public var hidden: Bool
    /// Everything else drawn with it (style name, margins, override, word times), in canonical form.
    public var settings: String
    /// Its place among the lines of its track drawn at the same time (0: drawn first), in the order the App stacks them.
    public var stack: Int

    public init(id: String, start: Double, end: Double, text: String, track: Track = .original, hidden: Bool = false,
                settings: String = "", stack: Int = 0) {
        self.track = track
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.hidden = hidden
        self.settings = settings
        self.stack = stack
    }
}

/// A text, shape or filter on the timeline, in canonical form.
public struct SnapshotItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text, shape, filter
    }

    public var kind: Kind
    public var id: String
    public var start: Double
    public var end: Double
    /// Everything but its id and timing, in canonical form.
    public var settings: String

    public init(kind: Kind, id: String, start: Double, end: Double, settings: String) {
        self.kind = kind
        self.id = id
        self.start = start
        self.end = end
        self.settings = settings
    }
}
