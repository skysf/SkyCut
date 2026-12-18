import Foundation

// MARK: - The person's rows of spots: which reason a row names, and in what order the rows come (edit receipt plan section 9)
//
// What it covers: each spot reason's group, the same as the person's counts count the finding it names (EditReceiptCounts):
// needs a look (a cut with a side on speech or on other sound, a click hint, a split word, a picture out of step with its own
// sound or no longer linked to it, a replaced sound that needs a look, a subtitle that no longer matches, a clip at another
// frame rate), unverified (a cut side not measured, a pair or a replacement SkyCut can't tell), or a plain change (an edited
// or moved track, a text, shape, filter or cue, a cut in a quiet spot or at the file's own edge). A code shot's kinds (code-shots
// plan section 9) take their groups here already: a tied item off its moment, an item no longer on one and a simpler drawing
// need a look, a moment that changed and a shot drawn again are plain; the receipt finds them and the counts count them from
// its moments section (that plan's commit 11), nothing before. Inside a group, a priority:
// a word cut first, then sync and sound, subtitles, clicks; every needs-a-look reason before every unverified one before every
// plain one. A row names its spot's first reason by priority (the earlier on a tie), shows that reason's own time, and its
// rows come by that reason's group, then by its time. A click on a row lands a spot's padding before that time
// (EditTolerances.landing). The JSON is not involved: these are the App's rows.
// What it doesn't: the reasons themselves (EditReceiptKinds, EditReceiptSummary), the counts (EditReceiptCounts), the words
// (the App's ReceiptWords), how many rows are shown (the App's ReceiptRows).

/// Where a spot's reason belongs among the person's counts, in the order the rows list them.
public enum SpotGroup: Int, Comparable, Sendable {
    /// A finding to look at (counted under "needs a look").
    case needsLook
    /// Something SkyCut could not check there (counted under "unverified").
    case unverified
    /// A change and nothing else.
    case plain

    public static func < (lhs: SpotGroup, rhs: SpotGroup) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension SpotReason {
    /// Its group, as the counts count the finding it names.
    public var group: SpotGroup {
        switch self {
        case .clippedWord, .clickHint, .subtitle, .frameRate, .offMoment, .nearMoment, .steppedDown: return .needsLook
        case .cut(_, let verdicts):
            if verdicts.contains(.onSpeech) || verdicts.contains(.onSound) { return .needsLook }
            return verdicts.contains(.unverified) ? .unverified : .plain
        case .sync(let status): return status == .unverified ? .unverified : .needsLook
        case .replacedSound(let status): return status == .needsLook ? .needsLook : .unverified
        case .moved, .edited, .item, .moment, .drawnAgain: return .plain
        }
    }

    /// Which reason a row names first (lower first): the group, then the order inside it.
    public var priority: Int { group.rawValue * 100 + rankInGroup }

    /// Needs a look: a word cut, a cut on speech, a word maybe cut, out of step, unlinked, replaced sound, subtitle, click,
    /// a cut on other sound, frame rate, then a code shot's: a tied item off its moment, an item no longer on one, a simpler
    /// drawing. Unverified: a cut not measured, a pair, a replacement. Plain: a cut in a quiet spot or at the file's edge, a
    /// move, an edit, an item, a moment that changed, a shot drawn again.
    private var rankInGroup: Int {
        switch self {
        case .clippedWord(_, let maybe): return maybe ? 2 : 0
        case .cut(_, let verdicts):
            if verdicts.contains(.onSpeech) { return 1 }
            return verdicts.contains(.onSound) ? 8 : 0
        case .sync(let status): return status == .drift ? 3 : status == .unlinked ? 4 : 1
        case .replacedSound(let status): return status == .needsLook ? 5 : 2
        case .subtitle: return 6
        case .clickHint: return 7
        case .frameRate: return 9
        case .offMoment: return 10
        case .nearMoment: return 11
        case .steppedDown: return 12
        case .moved: return 1
        case .edited: return 2
        case .item: return 3
        case .moment: return 4
        case .drawnAgain: return 5
        }
    }
}

extension Spot {
    /// The reason its row names, with its own time: the first by priority, the earlier on a tie.
    public var lead: SpotMark? {
        marks.min { ($0.reason.priority, $0.at) < ($1.reason.priority, $1.at) }
    }
}

extension EditReceipt {
    /// Every spot as the person's rows: by their lead reason's group (needs a look, unverified, plain), then by its time. Ranked
    /// from all of them (`allSpots`), not only the first `maxSpots` the JSON lists, so a problem past those still comes first.
    public var spotRows: [Spot] { Self.rows(of: allSpots.isEmpty ? spots : allSpots) }

    /// Spots the rows can't name: only a receipt without `allSpots` (read back from JSON) counts its overflow this way.
    public var unrankedSpots: Int { allSpots.isEmpty ? moreSpots : 0 }

    /// What "Watch only these spots" plays: every spot the rows rank (`allSpots`; the listed `spots` for a receipt read back from
    /// JSON), in time order, so a problem past the JSON's first `maxSpots` that leads the rows is played too (Codex CXRCPT5,
    /// round 1b's "found, not fixed").
    public var watchedSpots: [Spot] {
        (allSpots.isEmpty ? spots : allSpots).enumerated().sorted { ($0.element.from, $0.offset) < ($1.element.from, $1.offset) }
            .map(\.element)
    }

    /// `spots` in the rows' order (a spot without kinds, as one read back from JSON, goes last, in its place).
    public static func rows(of spots: [Spot]) -> [Spot] {
        spots.enumerated().sorted { a, b in
            let (x, y) = (a.element.lead, b.element.lead)
            let keyA = (x?.reason.group.rawValue ?? Int.max, x?.at ?? .infinity, a.offset)
            let keyB = (y?.reason.group.rawValue ?? Int.max, y?.at ?? .infinity, b.offset)
            return keyA < keyB
        }.map(\.element)
    }
}
