import Foundation

// MARK: - Who holds after a round what a tied item held before it (code-shots plan section 9)
//
// What it covers: both sides' items (EditMomentItems). For each item tied before the round, who holds its tied second now (`holders`):
// itself, when its tie is the same or it still shows or plays that second; else for a clip the one that plays that second of the same media
// instead (EditPlaybackMatch), for a subtitle line its half with the same tie. For each item tied after the round, whether it, or what it
// holds, was there before (`known`). So material that was cut, pasted, put back or put in again is neither gone nor new. And how far an item
// moved whole, its both ends by as much.
// What it doesn't: which moment is which (EditMomentGroups), what became of a tie (EditMomentTies).
// Cost: by id; the clips of one media only for a tied second that another clip may hold now.

struct EditMomentLineage: Equatable, Sendable {
    let before: EditMomentItems
    let after: EditMomentItems
    /// By the item it was on: who holds a before tie's second now (none: nobody does).
    private(set) var holders: [String: String] = [:]
    /// The items tied after the round that were there before it, themselves or what they hold.
    private(set) var known: Set<String> = []
    private let epsilon: Double

    init(before: EditSnapshot, after: EditSnapshot, groups: EditMomentGroups, half: Double, epsilon: Double) {
        (self.before, self.after, self.epsilon) = (EditMomentItems(before), EditMomentItems(after), epsilon)
        guard !before.ties.isEmpty || !after.ties.isEmpty else { return }
        let old = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        var seconds: [String: Set<Double>] = [:], halves: Set<String> = []
        for tie in before.ties {
            if holds(tie) || new[tie.item].map({ groups.sameTie(tie, $0, epsilon: epsilon) }) == true {
                holders[tie.item] = tie.item
            } else if tie.kind == "subtitle" {
                guard let half = after.ties.first(where: {
                    $0.kind == tie.kind && !halves.contains($0.item) && groups.sameTie(tie, $0, epsilon: epsilon) && isHalf($0, of: tie)
                }) else { continue }
                holders[tie.item] = half.item
                halves.insert(half.item)
            } else if let asset = self.before[tie.item]?.asset, let second = tie.anchor {
                seconds[asset, default: []].insert(second)
            }
        }
        for tie in after.ties {
            if self.before[tie.item] != nil || (tie.kind == "subtitle" && wasPart(tie.item, of: before.subtitles)) {
                known.insert(tie.item)
            } else if let asset = self.after[tie.item]?.asset, let second = tie.anchor {
                seconds[asset, default: []].insert(second)
            }
        }
        guard !seconds.isEmpty else { return }
        let shifts = Dictionary((groups.pairs + groups.hits).map { ("\($0.before.shot.id)#\($0.before.name)", $0.after.at - $0.before.at) },
                                uniquingKeysWith: { first, _ in first })
        for (asset, asked) in seconds {
            let sides = asked.sorted().map { second in
                (second, players(of: second, in: asset, on: self.before, notOn: self.after, ties: old),
                 players(of: second, in: asset, on: self.after, notOn: self.before, ties: new))
            }
            var matched = EditPlaybackMatch.Known()
            for exactly in [true, false] {
                for (second, went, came) in sides {
                    for pair in EditPlaybackMatch.pairs(went, came, exactly: exactly, known: matched, groups: groups,
                                                        shift: { shifts["\($0.shot)#\($0.moment)"] }, half: half, epsilon: epsilon) {
                        matched.add(pair.before, pair.after)
                        if new[pair.after.id] != nil { known.insert(pair.after.id) }
                        if holders[pair.before.id] == nil, old[pair.before.id]?.anchor == second { holders[pair.before.id] = pair.after.id }
                    }
                }
            }
        }
    }

    /// Whether the item a before tie was on still shows or plays its tied second.
    private func holds(_ tie: SnapshotTie) -> Bool {
        guard let now = after[tie.item] else { return false }
        return tie.anchor.map { now.time(of: $0, epsilon: epsilon) != nil } ?? true
    }

    /// The clips that play `second` of `asset` on one side and not on the other, in time order.
    private func players(of second: Double, in asset: String, on side: EditMomentItems, notOn other: EditMomentItems,
                         ties: [String: SnapshotTie]) -> [EditPlaybackMatch.Player] {
        (side.clips[asset] ?? []).compactMap { id -> EditPlaybackMatch.Player? in
            guard let item = side[id], let at = item.time(of: second, epsilon: epsilon), other[id]?.time(of: second, epsilon: epsilon) == nil
            else { return nil }
            return EditPlaybackMatch.Player(id: id, at: at, here: item, other: other[id], tie: ties[id])
        }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// Whether a line tied now is the other half of one that was, whichever way the cut went: the tied second belongs to the other one on
    /// each side, and one of the two lies inside the other (both moved with the moment by as much).
    private func isHalf(_ tie: SnapshotTie, of was: SnapshotTie) -> Bool {
        guard let from = before[was.item], let to = after[tie.item], let then = was.anchor, let now = tie.anchor,
              before[tie.item] == nil || after[was.item] == nil,
              after[was.item]?.time(of: then, epsilon: epsilon) == nil, before[tie.item]?.time(of: now, epsilon: epsilon) == nil else { return false }
        let shift = (tie.anchorAt ?? to.start) - (was.anchorAt ?? from.start)
        func inside(_ a: (Double, Double), _ b: (Double, Double)) -> Bool { b.0 <= a.0 + epsilon && a.1 <= b.1 + epsilon }
        let (a, b) = ((from.start + shift, from.end + shift), (to.start, to.end))
        return inside(a, b) || inside(b, a)
    }

    /// Whether a new line was part of one that was there: one that covered it and doesn't any more.
    private func wasPart(_ item: String, of lines: [SnapshotCue]) -> Bool {
        guard let now = after[item] else { return false }
        func covers(_ start: Double, _ end: Double) -> Bool { start <= now.start + epsilon && now.end <= end + epsilon }
        return lines.contains { $0.track == .original && covers($0.start, $0.end) && after[$0.id].map { covers($0.start, $0.end) } != true }
    }

    /// How far an after item moved whole since the before item it comes from: both its ends by as much, a clip's measured where its media
    /// was (nil: it didn't move whole, or they aren't one).
    func displacement(of item: String, since origin: String) -> Double? {
        guard let now = after[item], let was = before[origin], now.kind == was.kind, now.asset == was.asset else { return nil }
        var (head, tail) = (was.start, was.end)
        if now.asset != nil { (head, tail) = (was.place(of: now.sourceStart), was.place(of: now.sourceEnd)) }
        let shift = now.start - head
        return abs((now.end - tail) - shift) <= epsilon ? shift : nil
    }
}
