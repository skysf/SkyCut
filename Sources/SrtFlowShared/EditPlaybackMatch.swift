import Foundation

// MARK: - One second of one media: which clip plays it now instead of the one that did (code-shots plan section 9)
//
// What it covers: the clips that played one second of a media before a round and don't now, each matched with one that plays it now and
// didn't: a split's other piece, the whole its undo put back, the one the cut between two was moved into, the clip it was pasted or put in
// again as. Copies of one file can't be told apart by what they play, so each stands for one only and what says most goes first: matched
// already at another second, the same tie, a tie to the same moment, as far from its moment as it was, a tie to a moment of the same name
// (another shot put in its shot's place), where it was, a part of the same clip, and what is left in time order (as the runs are matched:
// EditRunMatch). A clip that plays the second on both sides is itself, and a copy beside the one it was made from is new.
// What it doesn't: which seconds are asked for (EditMomentLineage), what became of a tie (EditMomentTies).
// Cost: sorted lists and lookups; the last two steps go through what is left.

enum EditPlaybackMatch {
    /// A clip that plays the second on one side of the round only: where the second is, the clip here and on the other side, its tie here.
    struct Player {
        var id: String
        var at: Double
        var here: EditMomentItems.Item
        var other: EditMomentItems.Item?
        var tie: SnapshotTie?
    }

    /// `went` played it before and don't now, `came` play it now and didn't, both in time order. `known`: who went on as whom at another
    /// second; `shift`: how far a tie's moment moved on the timeline (nil: not shown on both sides).
    static func pairs(_ went: [Player], _ came: [Player], known: [String: Set<String>], groups: EditMomentGroups,
                      shift: (SnapshotTie) -> Double?, half: Double, epsilon: Double) -> [(before: String, after: String)] {
        guard !went.isEmpty, !came.isEmpty else { return [] }
        let all = Array(came.indices), grown = all.filter { came[$0].other != nil }
        let byID = Dictionary(all.map { (came[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        let tied = Dictionary(grouping: all.filter { came[$0].tie != nil }) { came[$0].tie!.moment }
        var rest = went, open = Array(repeating: true, count: came.count), pairs: [(before: String, after: String)] = []
        /// Each one left with the first of its candidates that is free, may be it and fits.
        func match(_ candidates: (Player) -> [Int], where fits: (Player, Player) -> Bool = { _, _ in true }) {
            rest.removeAll { one in
                guard let index = candidates(one).first(where: { open[$0] && mayBe(one, came[$0]) && fits(one, came[$0]) }) else { return false }
                open[index] = false
                pairs.append((one.id, came[index].id))
                return true
            }
        }
        /// Those that play it within `tolerance` of a time.
        func around(_ time: Double, _ tolerance: Double) -> [Int] {
            var low = 0, high = came.count
            while low < high {
                let middle = (low + high) / 2
                if came[middle].at < time - tolerance { low = middle + 1 } else { high = middle }
            }
            return Array(all[low...].prefix { came[$0].at <= time + tolerance })
        }
        match { (known[$0.id] ?? []).compactMap { byID[$0] }.sorted() }
        /// Those tied to a moment of the same name.
        func namesakes(_ one: Player) -> [Int] { one.tie.flatMap { tied[$0.moment] } ?? [] }
        match(namesakes) { groups.sameTie($0.tie!, $1.tie!, epsilon: epsilon) }
        match(namesakes) { groups.sameMoment($0.tie!, $1.tie!) }
        match { one in one.tie.flatMap(shift).map { around(one.at + $0, half) } ?? [] }
        match(namesakes)
        match { around($0.at, epsilon) }
        match { $0.other != nil ? all : grown }
        match { _ in all }
        return pairs
    }

    /// Whether what one played may have gone to the other: both pictures or both sounds, and where both are there on one side, two parts of
    /// one clip there, which share no seconds (but for an end pulled out a little), as a copy beside it does.
    private static func mayBe(_ was: Player, _ now: Player) -> Bool {
        guard was.here.picture == now.here.picture else { return false }
        if let stayed = was.other, !apart(stayed, now.here) { return false }
        if let earlier = now.other, !apart(earlier, was.here) { return false }
        return true
    }

    private static func apart(_ a: EditMomentItems.Item, _ b: EditMomentItems.Item) -> Bool {
        min(a.sourceEnd, b.sourceEnd) - max(a.sourceStart, b.sourceStart) < 0.5 * min(a.sourceEnd - a.sourceStart, b.sourceEnd - b.sourceStart)
    }
}
