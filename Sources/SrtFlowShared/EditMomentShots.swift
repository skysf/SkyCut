import Foundation

// MARK: - Which movie's frames a code shot shows, before and after a round (code-shots plan section 9; contract 5)
//
// What it covers: both sides' code-shot pieces by clip; what a piece was before (the same clip, the pieces of its placement that
// showed the same page seconds, else the run the receipt matched it with), so a shot drawn again is known also where a new clip of the
// same page stands in an old one's place; and whether two matched runs show the same movies, second for second: the run matching
// compares pages, never movies, so a run whose frames came from another movie is never counted unchanged (Codex CXSHOTS5 B4).
// What it doesn't: which pieces are one placement (EditMomentGroups), what the section says of them (EditMoments).
// Cost: linear in the shots and runs.

struct EditMomentShots {
    let before: [String: SnapshotShot]
    let after: [String: SnapshotShot]

    init(_ diff: EditDiff) {
        before = Dictionary(diff.before.shots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        after = Dictionary(diff.after.shots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// What `shot` was before the round: the same clip, and the pieces of its placement that showed some of its page seconds; none of
    /// them: the pieces of the run it was matched with that did (none: a new shot).
    func origins(of shot: SnapshotShot, placed: [SnapshotShot], matched: [SnapshotShot]) -> [SnapshotShot] {
        func shares(_ other: SnapshotShot) -> Bool { min(shot.sourceEnd, other.sourceEnd) - max(shot.sourceStart, other.sourceStart) > 1e-6 }
        let same = before[shot.id].map { [$0] } ?? []
        let origins = same + placed.filter { $0.id != shot.id && shares($0) }
        return origins.isEmpty ? matched.filter(shares) : origins
    }

    /// Each after piece's run's pieces before the round, for the picture runs the receipt matched.
    func matched(_ diff: EditDiff) -> [String: [SnapshotShot]] {
        guard !before.isEmpty else { return [:] }
        var result: [String: [SnapshotShot]] = [:]
        func note(_ old: EditRun, _ new: EditRun) {
            let pieces = old.pieces.compactMap { before[$0] }
            guard !pieces.isEmpty else { return }
            for piece in new.pieces { result[piece] = pieces }
        }
        // In order, out of order, and on another track.
        for track in diff.tracks where track.kind == .picture {
            for pair in track.unchanged + track.reordered { note(track.before[pair.before], track.after[pair.after]) }
        }
        for move in diff.crossMoves {
            guard let from = diff.track(move.beforeTrack), let to = diff.track(move.afterTrack), from.kind == .picture else { continue }
            note(from.before[move.before], to.after[move.after])
        }
        return result
    }

    /// Whether two matched runs show the same movies wherever they show the same page seconds (pieces in order on both sides).
    func sameMovies(_ old: EditRun, _ new: EditRun) -> Bool {
        guard !before.isEmpty || !after.isEmpty else { return true }
        let was = old.pieces.compactMap { before[$0] }, now = new.pieces.compactMap { after[$0] }
        var (i, j) = (0, 0)
        while i < was.count, j < now.count {
            if min(was[i].sourceEnd, now[j].sourceEnd) - max(was[i].sourceStart, now[j].sourceStart) > 1e-6, was[i].movie != now[j].movie {
                return false
            }
            if was[i].sourceEnd <= now[j].sourceEnd { i += 1 } else { j += 1 }
        }
        return true
    }
}
