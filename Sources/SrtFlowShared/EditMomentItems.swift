import Foundation

// MARK: - Every item of a snapshot by id, for what follows or sits on a code shot's moment (code-shots plan section 9)
//
// What it covers: each clip (on any track, V1 and code shots included, and a muted sound or one on a hidden lane, which no track holds),
// text, shape, filter and subtitle line or translation: what it is, where it is (the person's own window, not one a transition widened),
// and for a clip the media seconds it plays; and where one of its own seconds is now. Whether an item is still on the timeline is asked
// here and nowhere else, so nothing that still exists is told as gone (Codex CXSHOTS5 B6: a picture dragged to V1).
// What it doesn't: ties (EditMomentTies), which items may sit on a moment (EditNearMoments).
// Cost: linear in the snapshot.

struct EditMomentItems {
    struct Item {
        /// clip, text, shape, filter, subtitle or translation.
        var kind: String
        var start: Double
        var end: Double
        /// A clip's media and the seconds of it it plays; nil for the others, whose own seconds count from their start.
        var asset: String?
        var sourceStart = 0.0
        var speed = 1.0

        /// Where one of its own seconds (a tie's anchor: a clip's media second, else seconds from its start) is on the timeline; nil
        /// when the item doesn't show or play it (half-open, as splits give a second to the right piece).
        func time(of second: Double, epsilon: Double) -> Double? {
            let at = start + (second - sourceStart) / max(speed, 1e-9)
            return at >= start - epsilon && at < end - epsilon ? at : nil
        }
    }

    let byID: [String: Item]

    init(_ snapshot: EditSnapshot) {
        var items: [String: Item] = [:]
        for place in snapshot.silent {
            items[place.id] = Item(kind: "clip", start: place.start, end: place.end, asset: place.asset, sourceStart: place.sourceStart,
                                   speed: place.speed)
        }
        for track in snapshot.tracks {
            for piece in track.pieces {
                items[piece.id] = Item(kind: "clip", start: piece.ownStart, end: piece.ownEnd, asset: piece.asset,
                                       sourceStart: piece.ownSourceStart, speed: piece.speed)
            }
        }
        for item in snapshot.items { items[item.id] = Item(kind: item.kind.rawValue, start: item.start, end: item.end) }
        for cue in snapshot.subtitles {
            items[cue.id] = Item(kind: cue.track == .original ? "subtitle" : "translation", start: cue.start, end: cue.end)
        }
        byID = items
    }

    subscript(_ id: String) -> Item? { byID[id] }
}

extension SnapshotPiece {
    /// The clip's own start and end on the timeline, as the person set them (a transition widens the piece that renders).
    var ownStart: Double { start + (ownSourceStart - sourceStart) / max(speed, 1e-9) }
    var ownEnd: Double { start + (ownSourceEnd - sourceStart) / max(speed, 1e-9) }
}
