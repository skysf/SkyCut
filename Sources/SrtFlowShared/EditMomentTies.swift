import Foundation

// MARK: - Ties made, removed or changed in a round, and each tie's earlier self (code-shots plan section 9; Codex CXSHOTS5 B1)
//
// What it covers: every item whose tie to a code shot's moment is new, gone or another one (another moment, another shot, another second
// of the item, another offset), whether or not anything moved: a tie says what follows what from now on, and set_motion ties makes one
// without moving anything, so nothing else would tell. The item is the one that holds the tied second (EditMomentLineage): a piece the
// same round split off, a clip it was pasted as. It is the same tie when only the piece that names it changed: a split of the shot (the
// piece that shows the moment now), a split of the item (the piece that holds its second) and an undo of either; `earlier` keeps it, so
// what was on its moment, off it or followed before is known for that piece too.
// What it doesn't: an item new this round (its tie came with it) or gone with its tie (EditNearMoments), where the items are
// (followed, off_moment, near_moment).
// Cost: linear in the ties; a half of a line is looked for among the ties that went, and a tied new line among the lines.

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
    /// For each item tied after the round: the tie it had before, or the one of the item it is a piece of.
    private(set) var earlier: [String: SnapshotTie] = [:]
    /// Items before the round whose tie went on with another piece: neither untied nor gone.
    private(set) var handedOn: Set<String> = []

    init(before: EditSnapshot, after: EditSnapshot, lineage: EditMomentLineage, groups: EditMomentGroups, epsilon: Double) {
        guard !before.ties.isEmpty || !after.ties.isEmpty else { return }
        let old = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let tied = Set(after.ties.map(\.item))
        let went = before.ties.filter { !tied.contains($0.item) }
        /// The same moment, at the same offset.
        func same(_ was: SnapshotTie, _ tie: SnapshotTie) -> Bool { abs(was.offset - tie.offset) <= epsilon && groups.sameMoment(was, tie) }
        /// The tie of the item `tie`'s item is a piece of: that item isn't tied any more, and this piece holds the second that was.
        func handed(_ tie: SnapshotTie) -> SnapshotTie? {
            guard let second = tie.anchor else { return nil }
            if tie.kind == "subtitle" {
                return went.first { $0.kind == tie.kind && !handedOn.contains($0.item) && same($0, tie) && Self.halves($0, tie, lineage, epsilon) }
            }
            guard let origin = lineage.origin(of: tie.item, second: second), origin != tie.item, !tied.contains(origin), let was = old[origin],
                  !handedOn.contains(origin), let tiedSecond = was.anchor, lineage.holder(of: origin, second: tiedSecond) == tie.item else { return nil }
            return was
        }
        for tie in after.ties {
            guard let was = old[tie.item] ?? handed(tie) else {
                guard Self.wasThere(tie, before: before, lineage: lineage, epsilon: epsilon) else { continue }
                changes.append(TieChange(item: tie.item, kind: tie.kind, change: .made, shot: tie.shot, moment: tie.moment, at: tie.anchorAt ?? tie.start))
                continue
            }
            earlier[tie.item] = was
            if was.item != tie.item { handedOn.insert(was.item) }
            // The same second of it: one tied again where it stands names another second, or another offset. A line's half counts from its
            // own start, so there only where the second sits tells (`halves`).
            var sameSecond = true
            if was.item == tie.item || tie.kind != "subtitle", let then = was.anchor, let now = tie.anchor { sameSecond = abs(then - now) <= epsilon }
            guard !same(was, tie) || !sameSecond else { continue }
            let another = !groups.sameMoment(was, tie)
            changes.append(TieChange(item: tie.item, kind: tie.kind, change: .changed, shot: tie.shot, moment: tie.moment, at: tie.anchorAt ?? tie.start,
                                     wasShot: another ? was.shot : nil, wasMoment: another ? was.moment : nil))
        }
        for tie in went where !handedOn.contains(tie.item) {
            let item = tie.anchor.flatMap { lineage.holder(of: tie.item, second: $0) } ?? tie.item
            guard let now = lineage.after[item] else { continue }
            changes.append(TieChange(item: item, kind: tie.kind, change: .removed, shot: tie.shot, moment: tie.moment, at: now.start))
        }
        changes.sort { ($0.at, $0.item) < ($1.at, $1.item) }
    }

    /// Whether a line that was tied and one tied now are a line and its half, whichever way the split went: the tied second belongs to the
    /// other one on each side, and one of the two lies inside the other (both moved with the moment by as much).
    private static func halves(_ was: SnapshotTie, _ tie: SnapshotTie, _ lineage: EditMomentLineage, _ epsilon: Double) -> Bool {
        guard let from = lineage.before[was.item], let to = lineage.after[tie.item], let then = was.anchor, let now = tie.anchor,
              lineage.before[tie.item] == nil || lineage.after[was.item] == nil,
              lineage.after[was.item]?.time(of: then, epsilon: epsilon) == nil, lineage.before[tie.item]?.time(of: now, epsilon: epsilon) == nil
        else { return false }
        let shift = (tie.anchorAt ?? to.start) - (was.anchorAt ?? from.start)
        func inside(_ a: (Double, Double), _ b: (Double, Double)) -> Bool { b.0 <= a.0 + epsilon && a.1 <= b.1 + epsilon }
        let (a, b) = ((from.start + shift, from.end + shift), (to.start, to.end))
        return inside(a, b) || inside(b, a)
    }

    /// Whether what a tie holds was on the timeline before the round: its item, a clip of the same media that played its second and
    /// doesn't any more, or for a line the one it was split from. A clip or line added this round brought its tie with it.
    private static func wasThere(_ tie: SnapshotTie, before: EditSnapshot, lineage: EditMomentLineage, epsilon: Double) -> Bool {
        if lineage.before[tie.item] != nil { return true }
        guard tie.kind == "subtitle" else { return tie.anchor.flatMap { lineage.origin(of: tie.item, second: $0) } != nil }
        guard let now = lineage.after[tie.item] else { return false }
        func covers(_ start: Double, _ end: Double) -> Bool { start <= now.start + epsilon && now.end <= end + epsilon }
        return before.subtitles.contains { line in
            line.track == .original && covers(line.start, line.end) && lineage.after[line.id].map { covers($0.start, $0.end) } != true
        }
    }
}
