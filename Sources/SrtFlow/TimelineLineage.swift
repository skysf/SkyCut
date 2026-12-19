import Foundation

// MARK: - Which clip a new piece was cut from, within one edit (linkage; B138 and Codex CXRCPT2 B)
//
// What it covers: an edit that cuts a clip into pieces (a split, cut_speech's keeps and removals, a freeze) gives each new
// piece the id of the clip it was cut from (`EditClip.cutFrom`, set by TimelineClipSplit, never saved). Pieces cut from a
// piece made in the same edit lead back through it. So linkage knows, for each clip before the edit, which new pieces carry
// its source — even when the original id is gone (a head cut removes it), and never the pieces of another playback of the
// same recording (two overlapping takes split at the same second).
// What it doesn't: the rules that use it (the V1 ledger in TimelineLinkage, CaptionSourceFollow for a sound off V1).

struct TimelineLineage {
    /// For each clip before the edit: the pieces this edit cut from it, in their source order.
    private(set) var pieces: [UUID: [TimelineLinkage.Piece]] = [:]
    /// New clips with no known origin (pasted, added, duplicated): never a continuation of an existing clip by lineage.
    private(set) var unrooted: [TimelineLinkage.Piece] = []

    /// `mainOnly`: only V1's new pieces (the V1 ledger). What was there before is every clip on any track.
    init(before: TimelineState, after: TimelineState, mainOnly: Bool = false) {
        var existing: Set<UUID> = []
        ClipScan.each(in: before) { existing.insert($0.pointee.id) }
        var made: [EditClip] = []
        if mainOnly {
            for clip in after.mainClips where !existing.contains(clip.id) { made.append(clip) }
        } else {
            ClipScan.each(in: after) { if !existing.contains($0.pointee.id) { made.append($0.pointee) } }
        }
        let madeByID = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for clip in made {
            // Lead back through pieces made in this edit to a clip that was there before (at most as many steps as pieces).
            var origin = clip.cutFrom
            var steps = 0
            while let current = origin, !existing.contains(current), let parent = madeByID[current], steps < made.count {
                origin = parent.cutFrom
                steps += 1
            }
            if let root = origin, existing.contains(root) {
                pieces[root, default: []].append(TimelineLinkage.Piece(clip))
            } else {
                unrooted.append(TimelineLinkage.Piece(clip))
            }
        }
        for key in pieces.keys { pieces[key]?.sort { $0.sourceStart < $1.sourceStart } }
    }

    /// Whether the edit cut anything: a clip that wasn't there before and says which one it was cut from. Most edits (every drag step) didn't, and
    /// then nothing has pieces to ask for. One look through the clips after, and one through those before once anything was split in this run of
    /// the app (`cutFrom` stays on the piece).
    static func cuts(before: TimelineState, after: TimelineState) -> Bool {
        var pieces: [UUID] = []
        ClipScan.each(in: after) { if $0.pointee.cutFrom != nil { pieces.append($0.pointee.id) } }
        guard !pieces.isEmpty else { return false }
        var existing: Set<UUID> = []
        ClipScan.each(in: before) { existing.insert($0.pointee.id) }
        return pieces.contains { !existing.contains($0) }
    }

    /// The pieces this edit cut from `id`.
    func cut(from id: UUID) -> [TimelineLinkage.Piece] { pieces[id] ?? [] }
}
