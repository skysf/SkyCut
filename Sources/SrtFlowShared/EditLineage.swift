import Foundation

// MARK: - What each run before the round lives on in after it (pairs, words; plan sections 4.3, 4.4)
//
// What it covers: per run before the round (key "track#index"), the runs after it that keep one of its clips on a track of
// the same kind (`kept`: identity by surviving clip id, the strongest: a repeated take never shares a clip), else the run
// matched to it (unchanged, reordered, changed, moved to another lane), unless that run is kept by another run's clips (a
// twin matched by content never takes the other twin's place). `claimed`: every run after that some run before lives on in.
// Codex CXRCPT1 finding 10 and S3, CXRCPT2 F.
// What it doesn't: what pairs and words do with it (EditPairs, EditWords).

struct EditLineage {
    /// Runs after keeping one of its clips (same kind of track).
    let kept: [String: Set<String>]
    /// Its lineage: `kept` where it has some, else the runs matched to it that no other run keeps.
    let descendants: [String: Set<String>]
    let claimed: Set<String>

    init(_ diff: EditDiff) {
        var matched: [String: Set<String>] = [:], kept: [String: Set<String>] = [:]
        var byClip: [String: [String]] = [:]
        for track in diff.tracks {
            for pair in track.unchanged + track.reordered { matched["\(track.track)#\(pair.before)", default: []].insert("\(track.track)#\(pair.after)") }
            for change in track.changed { matched["\(track.track)#\(change.before)", default: []].insert("\(track.track)#\(change.after)") }
            for (index, run) in track.after.enumerated() {
                for clip in run.pieces { byClip["\(track.kind.rawValue):\(clip)", default: []].append("\(track.track)#\(index)") }
            }
        }
        for move in diff.crossMoves { matched["\(move.beforeTrack)#\(move.before)", default: []].insert("\(move.afterTrack)#\(move.after)") }
        for track in diff.tracks {
            for (index, run) in track.before.enumerated() {
                for clip in run.pieces {
                    for key in byClip["\(track.kind.rawValue):\(clip)"] ?? [] { kept["\(track.track)#\(index)", default: []].insert(key) }
                }
            }
        }
        var owners: [String: Set<String>] = [:]
        for (before, afters) in kept { for after in afters { owners[after, default: []].insert(before) } }
        var descendants = kept
        for (before, afters) in matched where kept[before] == nil {
            let free = afters.filter { owners[$0] == nil }
            if !free.isEmpty { descendants[before] = free }
        }
        self.kept = kept
        self.descendants = descendants
        claimed = Set(descendants.values.flatMap { $0 })
    }
}
