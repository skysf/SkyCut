import Foundation

// MARK: - Every item of a snapshot by id, for what follows or sits on a code shot's moment (code-shots plan section 9)
//
// What it covers: each clip (on any track, V1 and code shots included, and a muted sound or one on a hidden lane, which no track holds),
// text, shape, filter and subtitle line or translation: what it is, where it is (the person's own window, not one a transition widened),
// and for a clip the media seconds it plays; and where one of its own seconds is now.
// What it doesn't: the other side of a round (EditMomentLineage: whether an item is still there is asked there and nowhere else), ties
// (EditMomentTies), which items may sit on a moment (EditNearMoments).
// Cost: linear in the snapshot.

struct EditMomentItems: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        /// clip, text, shape, filter, subtitle or translation.
        var kind: String
        var start: Double
        var end: Double
        /// A clip's media, whether it is a picture of it (else only its sound), and the seconds of it it plays; nil for the others, whose
        /// own seconds count from their start.
        var asset: String?
        var picture = false
        var sourceStart = 0.0
        var speed = 1.0
        var sourceEnd: Double { sourceStart + (end - start) * speed }

        /// Whether two clips of one media can be two parts of one: they share no seconds (but for an end pulled out a little), as two copies do.
        func apart(from other: Item) -> Bool {
            min(sourceEnd, other.sourceEnd) - max(sourceStart, other.sourceStart) < 0.5 * min(sourceEnd - sourceStart, other.sourceEnd - other.sourceStart)
        }

        /// Where one of its own seconds (a tie's anchor: a clip's media second, else seconds from its start) is on the timeline by its
        /// own mapping, also when it doesn't show or play it.
        func place(of second: Double) -> Double { start + (second - sourceStart) / max(speed, 1e-9) }

        /// The same; nil when the item doesn't show or play it (half-open, as splits give a second to the right piece).
        func time(of second: Double, epsilon: Double) -> Double? {
            let at = place(of: second)
            return at >= start - epsilon && at < end - epsilon ? at : nil
        }
    }

    private let byID: [String: Item]
    /// The clips of each media.
    let clips: [String: [String]]

    init(_ snapshot: EditSnapshot) {
        var items: [String: Item] = [:], clips: [String: [String]] = [:]
        func add(_ id: String, _ item: Item) {
            guard items[id] == nil else { return }   // a clip's picture says where it is, before its sound
            items[id] = item
            if let asset = item.asset { clips[asset, default: []].append(id) }
        }
        for track in snapshot.tracks {
            for piece in track.pieces {
                add(piece.id, Item(kind: "clip", start: piece.ownStart, end: piece.ownEnd, asset: piece.asset, picture: track.kind == .picture,
                                   sourceStart: piece.ownSourceStart, speed: piece.speed))
            }
        }
        for place in snapshot.silent {
            add(place.id, Item(kind: "clip", start: place.start, end: place.end, asset: place.asset, sourceStart: place.sourceStart,
                               speed: place.speed))
        }
        for item in snapshot.items { add(item.id, Item(kind: item.kind.rawValue, start: item.start, end: item.end)) }
        for cue in snapshot.subtitles { add(cue.id, Item(kind: cue.track == .original ? "subtitle" : "translation", start: cue.start, end: cue.end)) }
        (byID, self.clips) = (items, clips)
    }

    subscript(_ id: String) -> Item? { byID[id] }
}

extension SnapshotPiece {
    /// The clip's own start and end on the timeline, as the person set them (a transition widens the piece that renders).
    var ownStart: Double { start + (ownSourceStart - sourceStart) / max(speed, 1e-9) }
    var ownEnd: Double { start + (ownSourceEnd - sourceStart) / max(speed, 1e-9) }
}
