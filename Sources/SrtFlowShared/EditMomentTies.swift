import Foundation

// MARK: - Ties made, removed or changed in a round, and each tie's earlier self (code-shots plan section 9; Codex CXSHOTS5 B1)
//
// What it covers: every item whose tie to a code shot's moment is new, gone or another one (another moment, another shot, another second
// of the item, another offset), whether or not anything moved: a tie says what follows what from now on, and set_motion ties makes one
// without moving anything, so nothing else would tell. The item named is the one that holds the tied second now (EditMomentLineage): a piece
// the same round split off, a clip it was pasted as. It is the same tie when only the piece that names it changed: a split of the shot (the
// piece that shows the moment now), a split of the item (the piece that holds its second), an undo of either, the same clip put in again
// with the same tie; `earlier` keeps it, so what was on its moment, off it or followed before is known for that piece too.
// What it doesn't: an item new this round (its tie came with it) or gone with its tie (EditNearMoments), where the items are
// (followed, off_moment, near_moment).
// Cost: linear in the ties.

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

struct EditMomentTies: Equatable, Sendable {
    /// In time order.
    private(set) var changes: [TieChange] = []
    /// For each item tied after the round: the tie it had before, or the one whose second it holds now.
    private(set) var earlier: [String: SnapshotTie] = [:]

    init(before: EditSnapshot, after: EditSnapshot, lineage: EditMomentLineage, groups: EditMomentGroups, epsilon: Double) {
        guard !before.ties.isEmpty || !after.ties.isEmpty else { return }
        let old = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        // Whose tied seconds an item holds now: its own, and those of what it took over (a cut put back: both halves').
        let held = Dictionary(grouping: before.ties.filter { lineage.holders[$0.item] != nil }) { lineage.holders[$0.item]! }
        /// The items whose tie went on, the same or another one, on themselves or on the piece that took its second: not untied.
        var goesOn: Set<String> = []
        for tie in after.ties {
            let here = held[tie.item] ?? [], at = tie.anchorAt ?? tie.start
            /// Its own, when nobody holds the second that was tied any more: the item was tied again.
            var own: SnapshotTie? { lineage.holders[tie.item] == nil ? old[tie.item] : nil }
            guard let was = here.first(where: { groups.sameTie($0, tie, epsilon: epsilon) }) ?? here.first(where: { $0.item == tie.item })
                    ?? own ?? here.first else {
                if lineage.known.contains(tie.item) {
                    changes.append(TieChange(item: tie.item, kind: tie.kind, change: .made, shot: tie.shot, moment: tie.moment, at: at))
                }
                continue
            }
            earlier[tie.item] = was
            goesOn.insert(was.item)
            guard !groups.sameTie(was, tie, epsilon: epsilon) else { continue }
            let another = !groups.sameMoment(was, tie)
            changes.append(TieChange(item: tie.item, kind: tie.kind, change: .changed, shot: tie.shot, moment: tie.moment, at: at,
                                     wasShot: another ? was.shot : nil, wasMoment: another ? was.moment : nil))
        }
        for tie in before.ties where !goesOn.contains(tie.item) {
            // Not when what holds it is tied to that very moment (two parts of one clip, made whole again).
            let item = lineage.holders[tie.item] ?? tie.item
            guard let now = lineage.after[item], new[item].map({ groups.sameMoment(tie, $0) }) != true else { continue }
            changes.append(TieChange(item: item, kind: tie.kind, change: .removed, shot: tie.shot, moment: tie.moment, at: now.start))
        }
        changes.sort { ($0.at, $0.item) < ($1.at, $1.item) }
    }
}
