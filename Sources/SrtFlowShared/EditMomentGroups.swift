import Foundation

// MARK: - Which pieces are one shot, and which moment is which, before and after a round (code-shots plan section 9)
//
// What it covers: the pieces of both sides joined into placements. Two pieces are one placement of a shot when they are the same clip
// (moved, re-rendered, trimmed) or continue each other: the same track, page and speed, the page's 0 s at the same timeline second, and
// page seconds that touch or overlap; on one side also two pieces that meet so with different pages (a split whose one half was rendered
// again). So a split, a join, an undo of either and a piece rebuilt under a new id compare as one shot (Codex CXSHOTS5 B3: undoing a
// neutral split read as a moment new and one gone). Then each shown moment before matched to itself after, inside its placement: the
// same clip's first, else the nearest in the page's timeline. And a moment still missing on one side matched to the same page's moment
// of that name elsewhere, when its piece went there: cut and pasted, or a split's other piece moved away from the first (a freeze, a clip
// inserted there), or an undo of either; a copy beside the piece it was made from is a new one.
// What it doesn't: what changed (EditMoments), ties (EditMomentTies), items (EditNearMoments).
// Cost: sorting the pieces of each page on each track, then one pass; moments by name.

/// A moment one piece shows: where it is, and its second measured from the page's 0 s on the timeline (the same when the piece moves
/// whole).
struct ShownMoment: Equatable, Sendable {
    var shot: SnapshotShot
    var name: String
    var at: Double
    /// The placement its piece belongs to (an index into `groups`).
    var group: Int

    var relative: Double { at - shot.anchor }
    /// The page second it is on.
    var second: Double { shot.sourceStart + (at - shot.start) * shot.speed }
}

/// A moment shown before and after the round.
struct MomentPair: Equatable, Sendable {
    var before: ShownMoment
    var after: ShownMoment

    /// Whether it moved, by more than `half`: within its shot (a shot carried whole moves none) and on the film (a shot that starts
    /// earlier by as much as its page has it later keeps it in its place).
    func moved(_ half: Double) -> Bool { abs(after.relative - before.relative) > half && abs(after.at - before.at) > half }
}

struct EditMomentGroups: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        var before: [SnapshotShot] = []
        var after: [SnapshotShot] = []
    }

    private(set) var groups: [Group] = []
    /// The moments pages declare: shown on both sides, only before, only after.
    private(set) var pairs: [MomentPair] = []
    private(set) var lost: [ShownMoment] = []
    private(set) var found: [ShownMoment] = []
    /// The pages' hits (ties name them `hit`) shown on both sides.
    private(set) var hits: [MomentPair] = []
    private var beforeGroup: [String: Int] = [:]
    private var afterGroup: [String: Int] = [:]
    /// The moments of `pairs` and `hits`, by the pieces that show them.
    private var carried: Set<String> = []

    init(before: [SnapshotShot], after: [SnapshotShot], epsilon: Double) {
        guard !before.isEmpty || !after.isEmpty else { return }
        place(before, after, epsilon: epsilon)
        (pairs, lost, found) = matched(hits: false)
        hits = matched(hits: true).pairs
        carried = Set((pairs + hits).map { Self.key($0.before.shot.id, $0.after.shot.id, $0.before.name) })
    }

    private static func key(_ before: String, _ after: String, _ moment: String) -> String { "\(before)\u{1}\(after)\u{1}\(moment)" }

    /// Whether two ties name one moment: the same name in the same placement, or on the piece that carried it elsewhere.
    func sameMoment(_ before: SnapshotTie, _ after: SnapshotTie) -> Bool {
        guard before.moment == after.moment else { return false }
        if let a = beforeGroup[before.shot], let b = afterGroup[after.shot], a == b { return true }
        return carried.contains(Self.key(before.shot, after.shot, after.moment))
    }

    /// Whether two ties are one: the same moment, at the same offset, by the same second of the item (two lines' seconds count from their own
    /// starts, so only one line's can be compared).
    func sameTie(_ before: SnapshotTie, _ after: SnapshotTie, epsilon: Double) -> Bool {
        guard abs(before.offset - after.offset) <= epsilon, sameMoment(before, after) else { return false }
        guard before.item == after.item || before.kind != "subtitle", let then = before.anchor, let now = after.anchor else { return true }
        return abs(then - now) <= epsilon
    }

    /// The pieces before the round of the placement an after piece belongs to (none: a new shot).
    func earlier(of after: String) -> [SnapshotShot] { afterGroup[after].map { groups[$0].before } ?? [] }

    // MARK: Placements

    private mutating func place(_ before: [SnapshotShot], _ after: [SnapshotShot], epsilon: Double) {
        let pieces = before.map { (after: false, shot: $0) } + after.map { (after: true, shot: $0) }
        var parent = Array(pieces.indices)
        func root(_ index: Int) -> Int {
            var at = index
            while parent[at] != at {
                parent[at] = parent[parent[at]]
                at = parent[at]
            }
            return at
        }
        func join(_ a: Int, _ b: Int) { parent[root(a)] = root(b) }
        // The same clip on both sides.
        var places: [String: Int] = [:]
        for (index, piece) in pieces.enumerated() {
            if let other = places[piece.shot.id] { join(index, other) } else { places[piece.shot.id] = index }
        }
        func lane(_ shot: SnapshotShot) -> String { "\(shot.track)\u{1}\((shot.speed * 1e6).rounded())" }
        // Pieces of one page that continue each other, on either side: the page's 0 s at the same second (a cluster measured from its
        // first piece), their seconds touching.
        for indices in Dictionary(grouping: pieces.indices, by: { "\(pieces[$0].shot.page)\u{1}\(lane(pieces[$0].shot))" }).values {
            var clusters: [[Int]] = [], first = -Double.infinity
            for index in indices.sorted(by: { (pieces[$0].shot.anchor, $0) < (pieces[$1].shot.anchor, $1) }) {
                if pieces[index].shot.anchor - first <= epsilon {
                    clusters[clusters.count - 1].append(index)
                } else {
                    clusters.append([index])
                    first = pieces[index].shot.anchor
                }
            }
            for cluster in clusters {
                var end = -Double.infinity, last = -1
                for index in cluster.sorted(by: { (pieces[$0].shot.sourceStart, $0) < (pieces[$1].shot.sourceStart, $1) }) {
                    if last >= 0, pieces[index].shot.sourceStart <= end + epsilon { join(index, last) }
                    end = max(end, pieces[index].shot.sourceEnd)
                    last = index
                }
            }
        }
        // Pieces that meet on one side with their pages' 0 s at the same second: the halves of one shot, whatever page each has now.
        for indices in Dictionary(grouping: pieces.indices, by: { "\(pieces[$0].after)\u{1}\(lane(pieces[$0].shot))" }).values {
            let ordered = indices.sorted { (pieces[$0].shot.start, $0) < (pieces[$1].shot.start, $1) }
            for (left, right) in zip(ordered, ordered.dropFirst()) {
                let (a, b) = (pieces[left].shot, pieces[right].shot)
                if abs(b.start - a.end) <= epsilon, abs(b.anchor - a.anchor) <= epsilon { join(left, right) }
            }
        }
        var slots: [Int: Int] = [:]
        for (index, piece) in pieces.enumerated() {
            let key = root(index)
            let slot = slots[key] ?? groups.count
            if slot == groups.count {
                slots[key] = slot
                groups.append(Group())
            }
            if piece.after {
                groups[slot].after.append(piece.shot)
                afterGroup[piece.shot.id] = slot
            } else {
                groups[slot].before.append(piece.shot)
                beforeGroup[piece.shot.id] = slot
            }
        }
    }

    // MARK: Moments

    /// The moments a placement's pieces show, in page order; `hits`: their pages' hits, else the ones they declare.
    private func shown(_ pieces: [SnapshotShot], in group: Int, hits: Bool) -> [ShownMoment] {
        pieces.sorted { ($0.sourceStart, $0.start) < ($1.sourceStart, $1.start) }.flatMap { shot in
            (hits ? shot.hit.map { [$0] } ?? [] : shot.moments ?? []).filter(\.shown).map {
                ShownMoment(shot: shot, name: $0.name, at: $0.at, group: group)
            }
        }
    }

    private func matched(hits: Bool) -> (pairs: [MomentPair], lost: [ShownMoment], found: [ShownMoment]) {
        var pairs: [MomentPair] = [], lost: [ShownMoment] = [], found: [ShownMoment] = []
        func nearest(_ moment: ShownMoment, in others: [ShownMoment], where fits: (ShownMoment) -> Bool) -> Int? {
            others.indices.filter { others[$0].name == moment.name && fits(others[$0]) }
                .min { abs(others[$0].relative - moment.relative) < abs(others[$1].relative - moment.relative) }
        }
        // Inside each placement: the same clip's first, else the nearest in the page's timeline; each once.
        for (index, group) in groups.enumerated() {
            var new = shown(group.after, in: index, hits: hits), rest: [ShownMoment] = []
            for moment in shown(group.before, in: index, hits: hits) {
                if let same = nearest(moment, in: new, where: { $0.shot.id == moment.shot.id }) {
                    pairs.append(MomentPair(before: moment, after: new.remove(at: same)))
                } else {
                    rest.append(moment)
                }
            }
            for moment in rest {
                if let other = nearest(moment, in: new, where: { _ in true }) {
                    pairs.append(MomentPair(before: moment, after: new.remove(at: other)))
                } else {
                    lost.append(moment)
                }
            }
            found += new
        }
        guard !lost.isEmpty, !found.isEmpty else { return (pairs, lost, found) }
        // Elsewhere: the same page's moment on the piece that took those seconds there (a copy beside its original took none).
        let was = Dictionary(groups.flatMap(\.before).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Dictionary(groups.flatMap(\.after).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func went(_ from: ShownMoment, to: ShownMoment) -> Bool {
            // Two parts of one shot, not a copy beside it: they share less than half of the shorter one's page seconds (a half's end
            // may have been pulled out a little).
            func apart(_ a: SnapshotShot, _ b: SnapshotShot) -> Bool {
                min(a.sourceEnd, b.sourceEnd) - max(a.sourceStart, b.sourceStart) < 0.5 * min(a.sourceEnd - a.sourceStart, b.sourceEnd - b.sourceStart)
            }
            switch (now[from.shot.id], was[to.shot.id]) {
            case (nil, nil): return true
            case (let stayed?, nil): return apart(stayed, to.shot)
            case (nil, let before?): return apart(before, from.shot)
            case (_?, _?): return false
            }
        }
        var candidates = Dictionary(grouping: found.indices) { Self.key(found[$0].shot.page, "", found[$0].name) }
        var missing: [ShownMoment] = [], taken: Set<Int> = []
        for moment in lost {
            let name = Self.key(moment.shot.page, "", moment.name)
            // The nearest in the page's timeline; a piece carried whole keeps it exactly, and the first such one is taken.
            var nearest: (position: Int, away: Double)?
            for (position, index) in (candidates[name] ?? []).enumerated() {
                let away = abs(found[index].relative - moment.relative)
                guard away < nearest?.away ?? .infinity, went(moment, to: found[index]) else { continue }
                nearest = (position, away)
                if away <= 1e-6 { break }
            }
            guard let position = nearest?.position, let other = candidates[name]?.remove(at: position) else {
                missing.append(moment)
                continue
            }
            pairs.append(MomentPair(before: moment, after: found[other]))
            taken.insert(other)
        }
        return (pairs, missing, found.indices.filter { !taken.contains($0) }.map { found[$0] })
    }
}
