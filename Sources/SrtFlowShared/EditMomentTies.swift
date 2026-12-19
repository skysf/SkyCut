import Foundation

// MARK: - Ties made, removed or changed in a round (code-shots plan section 9; Codex CXSHOTS5 B1)
//
// What it covers: every item there before and after the round whose tie to a code shot's moment is new, gone or another one (another
// moment, another shot, another second of the item, another offset), whether or not anything moved: a tie says what follows what from
// now on, and set_motion ties makes one without moving anything, so nothing else would tell. It is the same tie when only the piece
// that names it changed: a split of the shot (the piece that shows the moment now), a split of the item (the piece that holds its
// second) and an undo of either.
// What it doesn't: an item new this round (its tie came with it) or gone with its tie (EditNearMoments), where the items are
// (followed, off_moment, near_moment).
// Cost: linear in the ties and items; a tie that went is compared with the ties that came to its own moment.

/// One item's tie that a round made, removed or changed.
public struct TieChange: Codable, Equatable, Sendable {
    public enum Change: String, Codable, Sendable {
        case made, removed, changed
    }

    public var item: String
    /// clip, text, shape, filter or subtitle.
    public var kind: String
    public var change: Change
    /// The moment it is tied to now (removed: was tied to).
    public var shot: String
    public var moment: String
    /// Its own second tied to the moment, on the timeline now (removed: the item's start).
    public var at: Double
    /// A changed tie to another shot or moment: the one before.
    public var wasShot: String?
    public var wasMoment: String?

    public init(item: String, kind: String, change: Change, shot: String, moment: String, at: Double, wasShot: String? = nil,
                wasMoment: String? = nil) {
        (self.item, self.kind, self.change, self.shot, self.moment, self.at) = (item, kind, change, shot, moment, at)
        (self.wasShot, self.wasMoment) = (wasShot, wasMoment)
    }
}

struct EditMomentTies {
    /// In time order.
    private(set) var changes: [TieChange] = []
    /// Items before the round whose tie went on with a piece of them (a split, or an undo of one): neither untied nor gone.
    private(set) var handedOn: Set<String> = []

    init(before: EditSnapshot, after: EditSnapshot, items: (before: EditMomentItems, after: EditMomentItems), groups: EditMomentGroups,
         epsilon: Double) {
        guard !before.ties.isEmpty || !after.ties.isEmpty else { return }
        let old = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        /// The same moment, at the same offset.
        func same(_ earlier: SnapshotTie, _ tie: SnapshotTie) -> Bool {
            abs(earlier.offset - tie.offset) <= epsilon && groups.sameMoment(earlier, tie)
        }
        var went: [String: [SnapshotTie]] = [:]
        for tie in before.ties where new[tie.item] == nil { went[tie.moment, default: []].append(tie) }
        for tie in after.ties {
            if let earlier = old[tie.item] {
                // The same second of the item: one tied again where it stands names another second, or another offset.
                let second = earlier.anchor.flatMap { was in tie.anchor.map { abs(was - $0) <= epsilon } } ?? true
                guard !same(earlier, tie) || !second else { continue }
                let another = !groups.sameMoment(earlier, tie)
                changes.append(TieChange(item: tie.item, kind: tie.kind, change: .changed, shot: tie.shot, moment: tie.moment,
                                         at: tie.anchorAt ?? tie.start, wasShot: another ? earlier.shot : nil, wasMoment: another ? earlier.moment : nil))
            } else if let index = went[tie.moment]?.firstIndex(where: { same($0, tie) && Self.handedOn($0, to: tie, items: items, epsilon: epsilon) }) {
                handedOn.insert(went[tie.moment]!.remove(at: index).item)
            } else if items.before[tie.item] != nil {
                changes.append(TieChange(item: tie.item, kind: tie.kind, change: .made, shot: tie.shot, moment: tie.moment, at: tie.anchorAt ?? tie.start))
            }
        }
        for tie in went.values.joined() {
            guard let item = items.after[tie.item] else { continue }
            changes.append(TieChange(item: tie.item, kind: tie.kind, change: .removed, shot: tie.shot, moment: tie.moment, at: item.start))
        }
        changes.sort { ($0.at, $0.item) < ($1.at, $1.item) }
    }

    /// Whether a tie that went from one item went on with a piece of it (splits divide clips and lines): the tied second belongs to the
    /// other piece, and the item that is there on both sides doesn't hold it on the side where it isn't tied.
    private static func handedOn(_ earlier: SnapshotTie, to tie: SnapshotTie, items: (before: EditMomentItems, after: EditMomentItems),
                                 epsilon: Double) -> Bool {
        guard earlier.kind == tie.kind, let was = earlier.anchor, let now = tie.anchor, let from = items.before[earlier.item],
              let to = items.after[tie.item], items.before[tie.item] == nil || items.after[earlier.item] == nil,
              items.after[earlier.item]?.time(of: was, epsilon: epsilon) == nil, items.before[tie.item]?.time(of: now, epsilon: epsilon) == nil
        else { return false }
        switch tie.kind {
        case "clip":
            return from.asset == to.asset && abs(was - now) <= epsilon
        case "subtitle":
            // The halves of one line lie inside it, whichever way the split went (both moved with the moment by as much).
            let shift = (tie.anchorAt ?? to.start) - (earlier.anchorAt ?? from.start)
            let (a, b) = ((from.start + shift, from.end + shift), (to.start, to.end))
            return (a.0 <= b.0 + epsilon && b.1 <= a.1 + epsilon) || (b.0 <= a.0 + epsilon && a.1 <= b.1 + epsilon)
        default:
            return false
        }
    }
}
