import Foundation

// MARK: - Which movie's frames a code shot shows, before and after a round (code-shots plan section 9; contract 5)
//
// What it covers: both sides' code-shot pieces by clip; the movies that showed a piece's page seconds before (its own clip's, for the
// seconds that clip didn't show the pieces' of its placement, and the run's the receipt matched it with), so a shot drawn again is known
// also where a new clip of the same page stands in an old one's place, and a copy that only moves there isn't one; and whether two
// matched runs show the same movies, second for second: the run matching compares pages, never movies, so a run whose frames came from
// another movie is never counted unchanged (Codex CXSHOTS5 B4).
// What it doesn't: which pieces are one placement (EditMomentGroups), what the section says of them (EditMoments).
// Cost: linear in the shots and runs.

struct EditMomentShots {
    let before: [String: SnapshotShot]
    let after: [String: SnapshotShot]

    init(_ diff: EditDiff) {
        before = Dictionary(diff.before.shots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        after = Dictionary(diff.after.shots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The pieces that showed `shot`'s page seconds before the round: its own clip; of its placement (`placed`) the ones that showed
    /// seconds its own clip didn't; and the ones of the run it was matched with (`matched`: what "unchanged" would compare it with).
    func origins(of shot: SnapshotShot, placed: [SnapshotShot], matched: [SnapshotShot]) -> [SnapshotShot] {
        let own = before[shot.id]
        func seconds(_ other: SnapshotShot, beyond own: SnapshotShot?) -> Double {
            let from = max(shot.sourceStart, other.sourceStart), to = min(shot.sourceEnd, other.sourceEnd)
            guard to > from, let own else { return to - from }
            return (to - from) - max(0, min(to, own.sourceEnd) - max(from, own.sourceStart))
        }
        return (own.map { [$0] } ?? []) + placed.filter { $0.id != shot.id && seconds($0, beyond: own) > 1e-6 }
            + matched.filter { $0.id != shot.id && seconds($0, beyond: nil) > 1e-6 }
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
