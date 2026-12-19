import Foundation

// MARK: - The receipt's moments section: what a round did to code shots and what follows them (code-shots plan section 9)
//
// What it covers: the section's values and its JSON. Moments that moved, appeared, went or are no longer shown in their piece; shots
// drawn again under another movie with their page unchanged (another method, another rendering environment, a recovery) and shots
// drawn with a simpler method than their page asks for; part renders narrowed to the frames they drew (their kept frames are byte for
// byte the movie the clip had); ties made, removed or changed (EditMomentTies' `TieChange`); tied items that moved with their moment
// (explained, like V1's carried moves); tied items more than half a frame off their moment plus offset, with why when the receipt can
// tell; items and V1 cuts that sat on a moment before the round and are off it now (report only). The JSON leaves out an empty list,
// and the receipt leaves the section out when nothing in it is there: a receipt of a project without code shots is byte for byte what
// it was.
// What it doesn't: finding them (EditMoments), spots and counts (EditReceiptSummary, EditReceiptCounts), the person's words.

public struct ReceiptMoments: Codable, Equatable, Sendable {
    public var moved: [MovedMoment] = []
    /// Moments that appeared on the film: a new shot's, one a render added, one shown again.
    public var appeared: [PlacedMoment] = []
    public var gone: [PlacedMoment] = []
    /// Trimmed out of their piece: `at` is where it would be.
    public var notShown: [PlacedMoment] = []
    public var drawnAgain: [DrawnShot] = []
    public var steppedDown: [DrawnShot] = []
    public var partRenders: [PartRender] = []
    public var ties: [TieChange] = []
    public var followed: [FollowedItem] = []
    public var offMoment: [OffMomentItem] = []
    public var nearMoment: [NearMomentItem] = []

    public init() {}

    public var isEmpty: Bool {
        moved.isEmpty && appeared.isEmpty && gone.isEmpty && notShown.isEmpty && drawnAgain.isEmpty && steppedDown.isEmpty
            && partRenders.isEmpty && ties.isEmpty && followed.isEmpty && offMoment.isEmpty && nearMoment.isEmpty
    }

    /// What the person's "changed" counts from it (EditReceiptCounts): each moment that changed, each shot drawn again and each tie
    /// made, removed or changed.
    public var changedCount: Int { moved.count + appeared.count + gone.count + notShown.count + drawnAgain.count + ties.count }
    /// What the person's "needs a look" counts from it: each tied item off its moment, each item no longer on one, each simpler
    /// drawing.
    public var needsLookCount: Int { offMoment.count + nearMoment.count + steppedDown.count }

    private enum CodingKeys: String, CodingKey {
        case moved, appeared = "new", gone, notShown, drawnAgain, steppedDown, partRenders, ties, followed, offMoment, nearMoment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        moved = try c.decodeIfPresent([MovedMoment].self, forKey: .moved) ?? []
        appeared = try c.decodeIfPresent([PlacedMoment].self, forKey: .appeared) ?? []
        gone = try c.decodeIfPresent([PlacedMoment].self, forKey: .gone) ?? []
        notShown = try c.decodeIfPresent([PlacedMoment].self, forKey: .notShown) ?? []
        drawnAgain = try c.decodeIfPresent([DrawnShot].self, forKey: .drawnAgain) ?? []
        steppedDown = try c.decodeIfPresent([DrawnShot].self, forKey: .steppedDown) ?? []
        partRenders = try c.decodeIfPresent([PartRender].self, forKey: .partRenders) ?? []
        ties = try c.decodeIfPresent([TieChange].self, forKey: .ties) ?? []
        followed = try c.decodeIfPresent([FollowedItem].self, forKey: .followed) ?? []
        offMoment = try c.decodeIfPresent([OffMomentItem].self, forKey: .offMoment) ?? []
        nearMoment = try c.decodeIfPresent([NearMomentItem].self, forKey: .nearMoment) ?? []
    }

    /// Only the lists with something in them.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func put<T: Encodable>(_ list: [T], _ key: CodingKeys) throws { if !list.isEmpty { try c.encode(list, forKey: key) } }
        try put(moved, .moved)
        try put(appeared, .appeared)
        try put(gone, .gone)
        try put(notShown, .notShown)
        try put(drawnAgain, .drawnAgain)
        try put(steppedDown, .steppedDown)
        try put(partRenders, .partRenders)
        try put(ties, .ties)
        try put(followed, .followed)
        try put(offMoment, .offMoment)
        try put(nearMoment, .nearMoment)
    }
}

/// A moment shown before and after the round at another time.
public struct MovedMoment: Codable, Equatable, Sendable {
    public var shot: String
    public var moment: String
    /// Timeline seconds before and after.
    public var from: Double
    public var to: Double

    public init(shot: String, moment: String, from: Double, to: Double) {
        (self.shot, self.moment, self.from, self.to) = (shot, moment, from, to)
    }
}

/// A moment at one time: where it appeared, where it was (gone), where it would be (not shown).
public struct PlacedMoment: Codable, Equatable, Sendable {
    public var shot: String
    public var moment: String
    public var at: Double

    public init(shot: String, moment: String, at: Double) {
        (self.shot, self.moment, self.at) = (shot, moment, at)
    }
}

/// A shot whose movie was drawn this round: drawn again with its page unchanged, or drawn with a simpler method.
public struct DrawnShot: Codable, Equatable, Sendable {
    public enum Why: String, Codable, Sendable {
        /// Another method (a step-down, or the best one again).
        case anotherMethod = "another_method"
        /// Another rendering environment: another macOS build, WebKit or renderer.
        case anotherSystem = "another_system"
        /// Something else in its key: its fonts or its graphics adapter.
        case other
    }

    public var shot: String
    public var track: String
    /// Its piece on the timeline after the round.
    public var at: SourceSpan
    /// Drawn again: why its movie is another one. Nil for a simpler drawing.
    public var why: Why?
    /// A simpler drawing: the method used, the one the page wanted most, and what the render recorded about it.
    public var used: String?
    public var wanted: String?
    public var reason: String?

    public init(shot: String, track: String, at: SourceSpan, why: Why? = nil, used: String? = nil, wanted: String? = nil,
                reason: String? = nil) {
        (self.shot, self.track, self.at, self.why, self.used, self.wanted, self.reason) = (shot, track, at, why, used, wanted, reason)
    }
}

/// A part render that kept the frames of the very movie the clip had before the round, proven by both movies' receipts: only `redrawn`
/// changed; `kept` is byte for byte what was there. Timeline seconds of all the run renders (a transition shows more than the clip's own).
public struct PartRender: Codable, Equatable, Sendable {
    public var shot: String
    public var track: String
    public var redrawn: [SourceSpan]
    public var kept: [SourceSpan]

    public init(shot: String, track: String, redrawn: [SourceSpan], kept: [SourceSpan]) {
        (self.shot, self.track, self.redrawn, self.kept) = (shot, track, redrawn, kept)
    }
}

/// A tied item that moved with its moment (on it before and after), or a subtitle line or translation that went along with one, by `shift`
/// seconds.
public struct FollowedItem: Codable, Equatable, Sendable {
    public var item: String
    public var kind: String
    public var moment: String
    public var shift: Double
    /// What isn't tied itself: the tied item it went along with.
    public var with: String?

    public init(item: String, kind: String, moment: String, shift: Double, with: String? = nil) {
        (self.item, self.kind, self.moment, self.shift, self.with) = (item, kind, moment, shift, with)
    }
}

/// A tied item more than half a frame off its moment plus offset.
public struct OffMomentItem: Codable, Equatable, Sendable {
    public var item: String
    public var kind: String
    public var shot: String
    public var moment: String
    /// Its anchor's time minus where the tie puts it (the moment's time plus the offset).
    public var offBy: Double
    /// Where its anchor sits now.
    public var at: Double
    /// Why it isn't there, when the receipt can tell (SpotReason.OffMoment's raw values); nil otherwise.
    public var why: String?

    public init(item: String, kind: String, shot: String, moment: String, offBy: Double, at: Double, why: String? = nil) {
        (self.item, self.kind, self.shot, self.moment, self.offBy, self.at, self.why) = (item, kind, shot, moment, offBy, at, why)
    }
}

/// An item or a V1 cut that sat on a moment before the round and isn't on it now (or is gone, after being tied to it).
public struct NearMomentItem: Codable, Equatable, Sendable {
    public var item: String
    /// clip, text, shape, filter, subtitle, translation or cut (a V1 cut: `item` names its two clips).
    public var kind: String
    public var shot: String
    public var moment: String
    /// Where the moment was before the round and is now.
    public var was: Double
    public var now: Double
    /// The item is gone (a tied line merged into another, a tied item deleted): its tie went with it.
    public var gone: Bool?

    public init(item: String, kind: String, shot: String, moment: String, was: Double, now: Double, gone: Bool? = nil) {
        (self.item, self.kind, self.shot, self.moment, self.was, self.now, self.gone) = (item, kind, shot, moment, was, now, gone)
    }
}
