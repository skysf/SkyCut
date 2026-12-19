import Foundation

// MARK: - Runs that moved against what is around them, and holes that opened or closed (plan sections 3, 4.2)
//
// What it covers: per track, the runs matched in order whose shift nothing before them on their track explains. A shift is
// explained by material removed or added before it on the same track, by exactly the seconds it added or removed (a ripple)
// or by none (the gap took them), or by V1's picture under it (linkage carries what sits on a shot: the items' rule too, and
// such a shift is no measure for the runs after it), or by the code shot's moment its clip is tied to (on it before and after:
// rule 14 moved it; no measure for the runs after it either); a gap that only grew or shrank, or a change of settings,
// explains nothing. Consecutive unexplained runs with one shift are one moved block, told with its times and the edges that moved
// (its head, and its tail where the run after it stayed): the spots mark those edges, not the whole gap. And the holes: where
// material was removed or added between two runs that stayed, on V1's picture (black) or on a sound track (nothing heard
// there), the seconds with nothing on that track before and after when they differ.
// What it doesn't: the matching itself (EditRunMatch), what the receipt says about them (EditReceipt, EditReceiptSummary).

/// Runs that moved together against what is around them, unexplained by edits before them.
public struct MovedRuns: Codable, Equatable, Sendable {
    /// The track's name (V1, A2) and kind.
    public var track: String
    public var kind: SnapshotTrack.Kind
    public var runs: Int
    /// The first run's first clip and its file.
    public var clip: String
    public var file: String
    /// Timeline seconds the block covered before and covers now.
    public var before: SourceSpan
    public var after: SourceSpan
    /// Seconds later (+) or earlier (−).
    public var shift: Double
    /// The edges that moved, timeline seconds after the round: the block's head, and its tail where the run after it stayed.
    public var edges: [Double]
}

/// A stretch of one track with nothing on it (nothing shown on V1, nothing heard on a sound track) between two runs that
/// stayed, which grew or shrank because material was removed or added there.
public struct GapChange: Codable, Equatable, Sendable {
    public var track: String
    public var kind: SnapshotTrack.Kind
    /// Timeline seconds after the round, from the run before to the run after.
    public var at: SourceSpan
    /// Seconds with nothing on this track in that stretch, before the round and now.
    public var before: Double
    public var after: Double
}

public enum EditMoves {
    /// A moved block: positions into the track's matched runs (`unchanged`), its shift, and whether its tail moved too.
    struct Block {
        let first: Int
        var last: Int
        let shift: Double
        var tailMoved = false
    }

    /// One track's moved blocks, as the receipt reports them. `picture`: V1's picture shifts (nil on V1's picture itself);
    /// `moments`: tied items that moved with their code shot's moment, by clip id (EditDiff.followedShifts).
    static func moved(_ track: EditTrackDiff, picture: PictureShifts?, moments: [String: Double] = [:], epsilon: Double) -> [MovedRuns] {
        blocks(track, picture: picture, moments: moments, epsilon: epsilon).map { block in
            let first = track.unchanged[block.first], last = track.unchanged[block.last]
            let head = track.after[first.after], tail = track.after[last.after]
            return MovedRuns(
                track: track.name, kind: track.kind, runs: block.last - block.first + 1, clip: head.pieces[0], file: head.file,
                before: SourceSpan(start: track.before[first.before].start, end: track.before[last.before].end),
                after: SourceSpan(start: head.start, end: tail.end), shift: block.shift,
                edges: block.tailMoved ? [head.start, tail.end] : [head.start]
            )
        }
    }

    /// The runs (indices after the round) in moved blocks: never counted as unchanged.
    static func movers(_ track: EditTrackDiff, picture: PictureShifts?, moments: [String: Double] = [:], epsilon: Double) -> Set<Int> {
        Set(blocks(track, picture: picture, moments: moments, epsilon: epsilon).flatMap { block in
            (block.first...block.last).map { track.unchanged[$0].after }
        })
    }

    static func blocks(_ track: EditTrackDiff, picture: PictureShifts?, moments: [String: Double] = [:], epsilon: Double) -> [Block] {
        let anchors = track.unchanged
        var result: [Block] = []
        var reference = 0.0
        // The shift of the run before that V1's picture carried, until one is explained on this track: a run moved just as
        // much was carried along (where the picture under it changed, its shift isn't known).
        var carried: Double?
        var block: Block?
        for (position, pair) in anchors.enumerated() {
            let shift = track.after[pair.after].start - track.before[pair.before].start
            let previous = position > 0 ? anchors[position - 1] : nil
            let material = hasMaterial(track, between: previous, and: pair)
            // Material between explains exactly the time it added or removed (a ripple) or nothing (the gap took it); a
            // settings-only change adds none, so it never explains a move after it (Codex CXRCPT2 E).
            let added = material ? materialChange(track, between: previous, and: pair) : 0
            let explained = abs(shift - reference) <= epsilon || (material && abs(shift - (reference + added)) <= epsilon)
            let followsPicture = picture?.shift(at: track.before[pair.before].start, epsilon: epsilon)
                .map { abs($0 - shift) <= epsilon } == true
            let alongside = carried.map { abs(shift - $0) <= epsilon } == true
            // A tied item that moved with its moment (on it before and after): explained, and no measure for the runs after it.
            let followsMoment = !moments.isEmpty
                && track.after[pair.after].pieces.contains { moments[$0].map { abs($0 - shift) <= epsilon } == true }
            let moves = !explained && !followsPicture && !alongside && !followsMoment
            // Only a shift explained on this track is what the runs after it are measured against: one the picture under it
            // explains (linkage carried it) says nothing about them, so an effect that stayed behind is no move (13.5 item 4).
            if explained { (reference, carried) = (shift, nil) } else if followsPicture { carried = shift }
            if moves, let current = block, current.last == position - 1, !material, abs(current.shift - shift) <= epsilon {
                block?.last = position
                continue
            }
            // The block before ends here: its tail moved too, unless material sits right after it (that edit has its own spot).
            if var current = block {
                current.tailMoved = !material
                result.append(current)
                block = nil
            }
            if moves { block = Block(first: position, last: position, shift: shift) }
        }
        if let current = block { result.append(current) }
        return result
    }

    /// Runs left over (removed, added, changed, reordered) between two consecutive matched runs (`previous` nil: before the first), each side;
    /// not a crossed one, which is elsewhere because it followed its moment.
    static func leftOver(_ track: EditTrackDiff, between previous: RunPair?, and next: RunPair) -> (before: [EditRun], after: [EditRun]) {
        func runs(_ side: [EditRun], _ range: Range<Int>, besides crossed: [Int]) -> [EditRun] {
            range.isEmpty ? [] : range.filter { !crossed.contains($0) }.map { side[$0] }
        }
        return (runs(track.before, ((previous?.before ?? -1) + 1)..<next.before, besides: track.crossed.map(\.before)),
                runs(track.after, ((previous?.after ?? -1) + 1)..<next.after, besides: track.crossed.map(\.after)))
    }

    /// Whether any run is left over there.
    static func hasMaterial(_ track: EditTrackDiff, between previous: RunPair?, and next: RunPair) -> Bool {
        guard next.before - (previous?.before ?? -1) > 1 || next.after - (previous?.after ?? -1) > 1 else { return false }
        let left = leftOver(track, between: previous, and: next)
        return !left.before.isEmpty || !left.after.isEmpty
    }

    /// The timeline seconds the runs left over between two matched runs gained (+) or lost (−): what a ripple moves the rest by.
    /// Seconds covered, overlaps counted once: a centred dissolve overlaps its two shots without adding time, so it explains
    /// no move after it (Codex CXRCPT3 E), and a dissolve the magnet packed explains exactly the time its overlap took.
    static func materialChange(_ track: EditTrackDiff, between previous: RunPair?, and next: RunPair) -> Double {
        let left = leftOver(track, between: previous, and: next)
        return covered(left.after) - covered(left.before)
    }

    /// Timeline seconds the runs cover, overlaps counted once.
    static func covered(_ runs: [EditRun]) -> Double {
        var total = 0.0, cursor = -Double.infinity
        for run in runs.sorted(by: { $0.start < $1.start }) {
            total += max(0, run.end - max(run.start, cursor))
            cursor = max(cursor, run.end)
        }
        return total
    }

    /// One track's holes that changed: between two matched runs with material removed or added between them. Only V1's
    /// picture (a hole there is black) and sound tracks (a hole is nothing heard on that track).
    public static func gaps(_ track: EditTrackDiff, epsilon: Double) -> [GapChange] {
        guard track.kind == .sound || track.track == "picture:main" else { return [] }
        let anchors = track.unchanged
        var result: [GapChange] = []
        for (previous, next) in zip(anchors, anchors.dropFirst()) where hasMaterial(track, between: previous, and: next) {
            let from = track.before[previous.before].end, to = track.before[next.before].start
            let afterFrom = track.after[previous.after].end, afterTo = track.after[next.after].start
            let was = empty(track.before[(previous.before + 1)..<next.before], from: from, to: to)
            let now = empty(track.after[(previous.after + 1)..<next.after], from: afterFrom, to: afterTo)
            guard abs(was - now) > epsilon else { continue }
            result.append(GapChange(track: track.name, kind: track.kind, at: SourceSpan(start: afterFrom, end: max(afterFrom, afterTo)),
                                    before: was, after: now))
        }
        return result
    }

    /// Seconds of `from…to` that no shown or heard run covers.
    static func empty(_ runs: ArraySlice<EditRun>, from: Double, to: Double) -> Double {
        var covered = 0.0, cursor = from
        for run in runs.filter(\.isActive).sorted(by: { $0.start < $1.start }) {
            let start = max(run.start, cursor), end = min(run.end, to)
            if end > start { covered += end - start }
            cursor = max(cursor, min(run.end, to))
        }
        return max(0, (to - from) - covered)
    }
}
