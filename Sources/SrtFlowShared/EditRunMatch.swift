import Foundation

// MARK: - One track before and after: runs matched in order, and what is left (docs/plans/2026-12-17-edit-receipt.md 4.2)
//
// What it covers: the longest in-order matching of a track's runs before and after (a longest common subsequence over
// `EditRun.sameContent`, ties to surviving clip ids), then what is left over: a run with the same content out of order is
// reordered (two runs swapped are a change, listed with their times), a run sharing a clip with one on the other side is
// changed (trimmed, retimed, new settings; "changed by its neighbour" when only a neighbour's transition moved what renders),
// the rest removed or added. Between two matched runs, anything left over or a gap that grew or shrank is an edited span.
// Matched runs are unchanged; one that shifted is moved, explained by the spans before it (decision 2), never a change. A run whose tied
// clip kept to its code shot's moment is the same one wherever it is now (proven from the ties: EditFollowedRuns), never reordered, left over
// or another just like it (Codex CXSHOTS8 R2). Such runs hold the others in place, matched only as themselves, when they stayed or moved in
// step with them, and are left out of their matching when they went past them: whichever leaves more of the others as themselves. The ones
// that landed on another track are always left out. One out of order with the rest is `crossed`, explained too.
// What it doesn't: runs that left one track for another (EditDiff), pairs (EditPairs), words (EditWords).

/// A run before and a run after.
public struct RunPair: Equatable, Sendable {
    public var before: Int
    public var after: Int

    public init(before: Int, after: Int) {
        self.before = before
        self.after = after
    }
}

/// A run before and after that share a clip but not their content.
public struct RunChange: Equatable, Sendable {
    public var before: Int
    public var after: Int
    /// Its own source window, settings and level stayed: only a neighbour's transition moved what renders.
    public var byNeighbour: Bool
}

/// A stretch of one track where something changed, between two runs that stayed.
public struct EditedSpan: Equatable, Sendable {
    public var track: String
    /// Timeline seconds before and after (zero-length where nothing was, or is, there).
    public var before: SourceSpan
    public var after: SourceSpan
    /// The runs in it (indices into the track's runs before / after).
    public var beforeRuns: [Int]
    public var afterRuns: [Int]
    /// Nothing but the gap changed: how many seconds it grew (negative: shrank).
    public var gapChange: Double
}

/// One track compared.
public struct EditTrackDiff: Equatable, Sendable {
    public var track: String
    public var name: String
    public var kind: SnapshotTrack.Kind
    public var lane: String
    public var before: [EditRun]
    public var after: [EditRun]
    /// Matched in order: unchanged.
    public var unchanged: [RunPair]
    /// The same run, out of order because it or others followed their moments past each other: explained, no change.
    public var crossed: [RunPair] = []
    /// The same content, out of order.
    public var reordered: [RunPair]
    public var changed: [RunChange]
    public var removed: [Int]
    public var added: [Int]
    public var spans: [EditedSpan]

    /// Every run known on both sides with its content as it was.
    var matched: [RunPair] { unchanged + crossed + reordered }

    /// Unchanged runs whose position shifted: moved, explained by the spans before them.
    public func moved(epsilon: Double) -> [RunPair] {
        unchanged.filter { abs(after[$0.after].start - before[$0.before].start) > epsilon }
    }
}

public enum EditRunMatch {
    /// Compares one track's runs. The runs of clips that kept to their moment are known: the same ones on this track (`known`), and those on
    /// another track now (`left`) or from one (`came`).
    public static func diff(track: String, name: String, kind: SnapshotTrack.Kind, lane: String,
                            before: [EditRun], after: [EditRun], known: [RunPair] = [], left: Set<Int> = [], came: Set<Int> = [],
                            epsilon: Double) -> EditTrackDiff {
        let aside = (before: left.union(known.map(\.before)), after: came.union(known.map(\.after)))
        var unchanged = longestInOrder(before, after, besides: aside, epsilon: epsilon), crossed: [RunPair] = []
        if !known.isEmpty {
            let held = longestInOrder(before, after, besides: (left, came), known: known, epsilon: epsilon)
            /// How many of the others a matching takes for themselves.
            func themselves(_ chain: [RunPair]) -> Int {
                chain.filter { !aside.before.contains($0.before) && before[$0.before].sharesPiece(with: after[$0.after]) }.count
            }
            if themselves(held) >= themselves(unchanged) { unchanged = held }
        }
        let placed = Set(unchanged.map(\.before))
        for pair in known where !placed.contains(pair.before) {
            let place = unchanged.firstIndex { $0.before > pair.before } ?? unchanged.count
            let inOrder = (place == 0 || unchanged[place - 1].after < pair.after) && (place == unchanged.count || pair.after < unchanged[place].after)
            if inOrder { unchanged.insert(pair, at: place) } else { crossed.append(pair) }
        }
        var leftBefore = Set(before.indices).subtracting(aside.before).subtracting((unchanged + crossed).map(\.before))
        var leftAfter = Set(after.indices).subtracting(aside.after).subtracting((unchanged + crossed).map(\.after))
        let reordered = pairs(&leftBefore, &leftAfter, matches: { before[$0].sameContent(as: after[$1], epsilon: epsilon) },
                              preferring: { before[$0].sharesPiece(with: after[$1]) })
        let changed = pairs(&leftBefore, &leftAfter, matches: { before[$0].sharesPiece(with: after[$1]) }, preferring: { _, _ in true })
            .map { RunChange(before: $0.before, after: $0.after, byNeighbour: byNeighbour(before[$0.before], after[$0.after], epsilon)) }
        var diff = EditTrackDiff(
            track: track, name: name, kind: kind, lane: lane, before: before, after: after, unchanged: unchanged, crossed: crossed,
            reordered: reordered, changed: changed, removed: leftBefore.sorted(), added: leftAfter.sorted(), spans: []
        )
        diff.spans = spans(of: diff, epsilon: epsilon)
        return diff
    }

    /// The longest matching that keeps both orders (Hunt–Szymanski: candidates by exact key, then a longest increasing run
    /// of after-indices), so a long track costs about n log n, not n². Ties go to pairs that share a surviving clip. Without the runs
    /// in `besides`; the pairs in `known` only with each other.
    static func longestInOrder(_ before: [EditRun], _ after: [EditRun], besides aside: (before: Set<Int>, after: Set<Int>) = ([], []),
                               known: [RunPair] = [], epsilon: Double) -> [RunPair] {
        let own = Dictionary(known.map { ($0.before, $0.after) }, uniquingKeysWith: { first, _ in first })
        let taken = aside.after.union(known.map(\.after))
        // By exact key, each list sorted by source start: the candidates of a run are found by binary search.
        var byKey: [String: [Int]] = [:]
        for (index, run) in after.enumerated() where !taken.contains(index) { byKey[run.contentKey, default: []].append(index) }
        for key in byKey.keys { byKey[key]?.sort { after[$0].sourceStart < after[$1].sourceStart } }
        var candidates: [[Int]] = Array(repeating: [], count: before.count)
        var nodes: [(before: Int, after: Int, previous: Int)] = []
        var tails: [Int] = []
        for (index, run) in before.enumerated() where !aside.before.contains(index) {
            let list = byKey[run.contentKey] ?? []
            var low = 0, high = list.count
            while low < high {
                let middle = (low + high) / 2
                if after[list[middle]].sourceStart < run.sourceStart - epsilon { low = middle + 1 } else { high = middle }
            }
            var matching = own[index].map { [$0] } ?? []
            while own[index] == nil, low < list.count, after[list[low]].sourceStart <= run.sourceStart + epsilon {
                if after[list[low]].sameContent(as: run, epsilon: epsilon) { matching.append(list[low]) }
                low += 1
            }
            candidates[index] = matching
            for candidate in matching.sorted(by: >) {
                var low = 0, high = tails.count
                while low < high {
                    let middle = (low + high) / 2
                    if nodes[tails[middle]].after < candidate { low = middle + 1 } else { high = middle }
                }
                nodes.append((index, candidate, low > 0 ? tails[low - 1] : -1))
                if low == tails.count { tails.append(nodes.count - 1) } else { tails[low] = nodes.count - 1 }
            }
        }
        var chain: [RunPair] = []
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            chain.append(RunPair(before: nodes[cursor].before, after: nodes[cursor].after))
            cursor = nodes[cursor].previous
        }
        chain.reverse()
        // Ties: among the candidates that keep the order, a pair sharing a surviving clip wins (another run after for the
        // same run before, or another run before for the same run after).
        for position in chain.indices where !before[chain[position].before].sharesPiece(with: after[chain[position].after]) {
            let pair = chain[position]
            let lowBefore = position > 0 ? chain[position - 1].before : -1
            let highBefore = position + 1 < chain.count ? chain[position + 1].before : before.count
            let lowAfter = position > 0 ? chain[position - 1].after : -1
            let highAfter = position + 1 < chain.count ? chain[position + 1].after : after.count
            if let better = candidates[pair.before].first(where: {
                $0 > lowAfter && $0 < highAfter && before[pair.before].sharesPiece(with: after[$0])
            }) {
                chain[position].after = better
            } else if let better = ((lowBefore + 1)..<highBefore).first(where: {
                candidates[$0].contains(pair.after) && before[$0].sharesPiece(with: after[pair.after])
            }) {
                chain[position].before = better
            }
        }
        return chain
    }

    /// Pairs left-over runs where `matches` holds, those `preferring` holds first; takes them out of the two sets.
    static func pairs(_ left: inout Set<Int>, _ right: inout Set<Int>, matches: (Int, Int) -> Bool,
                      preferring: (Int, Int) -> Bool) -> [RunPair] {
        var result: [RunPair] = []
        for strict in [true, false] {
            var others = right.sorted()
            for index in left.sorted() {
                guard let position = others.firstIndex(where: { matches(index, $0) && (!strict || preferring(index, $0)) })
                else { continue }
                let other = others.remove(at: position)
                result.append(RunPair(before: index, after: other))
                left.remove(index)
                right.remove(other)
            }
        }
        return result.sorted { $0.before < $1.before }
    }

    /// The clip's media and the person's own window and settings stayed; only what renders moved (a neighbour's transition handles).
    static func byNeighbour(_ before: EditRun, _ after: EditRun, _ epsilon: Double) -> Bool {
        before.asset == after.asset && before.settings == after.settings && before.isActive == after.isActive && before.speed == after.speed
            && abs(before.ownSourceStart - after.ownSourceStart) <= epsilon && abs(before.ownSourceEnd - after.ownSourceEnd) <= epsilon
            && (before.head.transition > 0 || before.tail.transition > 0 || after.head.transition > 0 || after.tail.transition > 0)
    }

    /// The edited spans: between consecutive unchanged runs (and before the first, after the last), whatever was left over (a crossed run
    /// isn't), or the gap where only the gap changed.
    static func spans(of diff: EditTrackDiff, epsilon: Double) -> [EditedSpan] {
        let anchors = diff.unchanged, crossed = (before: Set(diff.crossed.map(\.before)), after: Set(diff.crossed.map(\.after)))
        var result: [EditedSpan] = []
        for position in 0...anchors.count {
            let previous = position > 0 ? anchors[position - 1] : nil
            let next = position < anchors.count ? anchors[position] : nil
            let beforeRuns = (((previous?.before ?? -1) + 1)..<(next?.before ?? diff.before.count)).filter { !crossed.before.contains($0) }
            let afterRuns = (((previous?.after ?? -1) + 1)..<(next?.after ?? diff.after.count)).filter { !crossed.after.contains($0) }
            let beforeFrom = previous.map { diff.before[$0.before].end } ?? 0
            let afterFrom = previous.map { diff.after[$0.after].end } ?? 0
            let beforeTo = next.map { diff.before[$0.before].start } ?? (beforeRuns.map { diff.before[$0].end }.max() ?? beforeFrom)
            let afterTo = next.map { diff.after[$0.after].start } ?? (afterRuns.map { diff.after[$0].end }.max() ?? afterFrom)
            let gapChange = next == nil ? 0 : (afterTo - afterFrom) - (beforeTo - beforeFrom)
            if beforeRuns.isEmpty, afterRuns.isEmpty, abs(gapChange) <= epsilon { continue }
            // Where something was removed (or added) on one side only, its place on the other side: moved with the run
            // before it and kept inside the gap there (a ripple delete leaves a point; a delete without one, its own time;
            // after the last run that stayed there is no end to keep it inside).
            let shift = previous.map { diff.after[$0.after].end - diff.before[$0.before].end } ?? 0
            let removed = beforeRuns.isEmpty ? nil : extent(beforeRuns.map { diff.before[$0] }, or: SourceSpan(start: beforeFrom, end: beforeTo))
            let added = afterRuns.isEmpty ? nil : extent(afterRuns.map { diff.after[$0] }, or: SourceSpan(start: afterFrom, end: afterTo))
            let beforeLimit = next == nil ? Double.infinity : beforeTo, afterLimit = next == nil ? Double.infinity : afterTo
            result.append(EditedSpan(
                track: diff.track,
                before: removed ?? added.map { clamp($0, by: -shift, within: beforeFrom, beforeLimit) } ?? SourceSpan(start: beforeFrom, end: beforeTo),
                after: added ?? removed.map { clamp($0, by: shift, within: afterFrom, afterLimit) } ?? SourceSpan(start: afterFrom, end: afterTo),
                beforeRuns: beforeRuns, afterRuns: afterRuns,
                gapChange: beforeRuns.isEmpty && afterRuns.isEmpty ? gapChange : 0
            ))
        }
        return result
    }

    /// `span` moved by `shift`, then kept inside `from…to`.
    private static func clamp(_ span: SourceSpan, by shift: Double, within from: Double, _ to: Double) -> SourceSpan {
        let start = min(max(span.start + shift, from), to)
        return SourceSpan(start: start, end: min(max(span.end + shift, start), to))
    }

    /// The stretch the runs cover, or `fallback` when there are none.
    private static func extent(_ runs: [EditRun], or fallback: SourceSpan) -> SourceSpan {
        guard let first = runs.map(\.start).min(), let last = runs.map(\.end).max() else { return fallback }
        return SourceSpan(start: first, end: last)
    }
}
