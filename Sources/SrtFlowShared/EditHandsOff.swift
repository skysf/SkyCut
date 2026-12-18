import Foundation

// MARK: - Hands-off ranges: the media an edit touched, so no automatic fix touches what the person did (plan section 8)
//
// What it covers: from the diff of one edit (the snapshots just before and just after it), the media it touched, as an asset
// and a stretch of that media's own seconds. A run removed, added, reordered, moved to another track, or moved against what is
// around it (a shift nothing before it explains) is touched whole. A run that kept a clip, its asset, speed, settings, level
// and mapping (timeline second ↔ media second) is touched only where it changed: the seconds it gained or lost at an end, and
// the fade or transition window at an end whose shape changed, the edge itself included. Runs matched in order whose shift is
// explained (a ripple) are untouched. The same rule tells what a fix touches in its dry run (EditFixes), so a fix and a hand
// edit are measured alike. Then merging (overlapping or touching stretches of one asset joined), and the test a fix must pass:
// nothing it touches meets a hands-off range, ends included. A range that can't be placed (asset "") meets every asset over its
// seconds, and so does a range or a touch whose identity isn't proven (a path: the same media may sit at another path).
// What it doesn't: who made an edit (the App's EditOrigin), when the diff is taken or where ranges are kept (the App's
// HandsOffRecorder and the project file, format 42).

/// Media a person changed by hand: no automatic fix touches it.
public struct HandsOffRange: Codable, Equatable, Hashable, Sendable {
    /// The media's content identity as runs carry it ("sha256:…"; "path:…" when it was not proven); "" when it can't be placed:
    /// it then meets every asset over its seconds.
    public var asset: String
    /// Where the media was when it was edited: a second way to recognise it.
    public var file: String
    /// The media's own seconds.
    public var source: SourceSpan

    public init(asset: String, file: String, source: SourceSpan) {
        self.asset = asset
        self.file = file
        self.source = source
    }
}

public enum EditHandsOff {
    /// What the edit `diff` compares touched, merged. `slipping`: clips whose head may have slipped in place (a fix that moves a
    /// cut by the clip's own in point: its start on the timeline stays, its tail's media too, so its body plays a little earlier
    /// or later): for their runs only the seconds gained or lost at the head count. A person's edit is measured without it.
    public static func ranges(_ diff: EditDiff, slipping: Set<String> = []) -> [HandsOffRange] {
        let epsilon = diff.tolerances.epsilon
        let picture = PictureShifts(diff.track("picture:main")), moments = diff.followedShifts
        var result: [HandsOffRange] = []
        func whole(_ run: EditRun) { result.append(range(run, from: run.sourceStart, to: run.sourceEnd)) }
        for track in diff.tracks {
            let movers = EditMoves.movers(track, picture: track.track == "picture:main" ? nil : picture, moments: moments, epsilon: epsilon)
            for pair in track.unchanged where movers.contains(pair.after) {
                whole(track.before[pair.before])
                whole(track.after[pair.after])
            }
            for pair in track.reordered {
                whole(track.before[pair.before])
                whole(track.after[pair.after])
            }
            for change in track.changed {
                let before = track.before[change.before], after = track.after[change.after]
                result += slipped(before, after, clips: slipping, epsilon: epsilon) ?? changed(before, after, epsilon: epsilon)
            }
            for index in track.removed { whole(track.before[index]) }
            for index in track.added { whole(track.after[index]) }
        }
        for move in diff.crossMoves {
            if let from = diff.track(move.beforeTrack) { whole(from.before[move.before]) }
            if let to = diff.track(move.afterTrack) { whole(to.after[move.after]) }
        }
        return merged(result)
    }

    /// A run that kept a clip: only where it changed when everything but its ends stayed (same asset, speed, settings, level,
    /// relation and mapping); whole on both sides otherwise.
    static func changed(_ before: EditRun, _ after: EditRun, epsilon: Double) -> [HandsOffRange] {
        let sameMapping = before.asset == after.asset && before.speed == after.speed && before.settings == after.settings
            && before.isActive == after.isActive && before.isAudioOnly == after.isAudioOnly && before.relation == after.relation
            && abs(before.anchor - after.anchor) <= epsilon
        guard sameMapping else {
            return [range(before, from: before.sourceStart, to: before.sourceEnd), range(after, from: after.sourceStart, to: after.sourceEnd)]
        }
        var result: [HandsOffRange] = []
        if abs(before.sourceStart - after.sourceStart) > epsilon || before.head != after.head {
            let reach = max(edgeSeconds(before.head), edgeSeconds(after.head)) * after.speed
            result.append(range(after, from: min(before.sourceStart, after.sourceStart),
                                to: max(before.sourceStart, after.sourceStart) + reach))
        }
        if abs(before.sourceEnd - after.sourceEnd) > epsilon || before.tail != after.tail {
            let reach = max(edgeSeconds(before.tail), edgeSeconds(after.tail)) * after.speed
            result.append(range(after, from: min(before.sourceEnd, after.sourceEnd) - reach,
                                to: max(before.sourceEnd, after.sourceEnd)))
        }
        return result
    }

    /// A run of `clips` whose head slipped in place (same asset, speed, settings, level and relation; its start on the timeline
    /// and its tail's media second kept): the seconds its head gained or lost, and its tail's window when its tail's shape changed.
    static func slipped(_ before: EditRun, _ after: EditRun, clips: Set<String>, epsilon: Double) -> [HandsOffRange]? {
        guard !clips.isDisjoint(with: before.pieces + after.pieces), before.asset == after.asset, before.speed == after.speed,
              before.settings == after.settings, before.isActive == after.isActive, before.isAudioOnly == after.isAudioOnly,
              before.relation == after.relation, abs(before.start - after.start) <= epsilon,
              abs(before.sourceEnd - after.sourceEnd) <= epsilon, abs(before.sourceStart - after.sourceStart) > epsilon else { return nil }
        let reach = max(edgeSeconds(before.head), edgeSeconds(after.head)) * after.speed
        var result = [range(after, from: min(before.sourceStart, after.sourceStart), to: max(before.sourceStart, after.sourceStart) + reach)]
        if before.tail != after.tail {
            let tail = max(edgeSeconds(before.tail), edgeSeconds(after.tail)) * after.speed
            result.append(range(after, from: after.sourceEnd - tail, to: after.sourceEnd))
        }
        return result
    }

    /// How far into its run an edge's shape reaches, in timeline seconds: its fade (or animation) or transition.
    static func edgeSeconds(_ edge: SnapshotEdge) -> Double { max(edge.fade, edge.transition) }

    static func range(_ run: EditRun, from start: Double, to end: Double) -> HandsOffRange {
        HandsOffRange(asset: run.asset, file: run.file, source: SourceSpan(start: max(0, start), end: max(start, end)))
    }

    /// One asset's overlapping or touching stretches joined (the first file named is kept), sorted by asset and start.
    public static func merged(_ ranges: [HandsOffRange]) -> [HandsOffRange] {
        var result: [HandsOffRange] = []
        for range in ranges.sorted(by: { ($0.asset, $0.source.start, $0.source.end) < ($1.asset, $1.source.start, $1.source.end) }) {
            if var last = result.last, last.asset == range.asset, range.source.start <= last.source.end + 1e-9 {
                last.source.end = max(last.source.end, range.source.end)
                result[result.count - 1] = last
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// The first hands-off range a touch of `asset` (at `file`) over `span` meets: the same asset, the same file, a range that
    /// can't be placed, or either identity not proven (kept by path: copied or relinked footage at another path may be the same
    /// media, Codex CXRCPT5, so the doubt holds the fix); spans that overlap or only touch meet (an edge the person put there is
    /// theirs).
    public static func meets(_ ranges: [HandsOffRange], asset: String, file: String, span: SourceSpan,
                             epsilon: Double) -> HandsOffRange? {
        ranges.first { range in
            (range.asset == asset || range.asset.isEmpty || range.asset.hasPrefix("path:") || asset.hasPrefix("path:")
                || (!file.isEmpty && range.file == file))
                && range.source.start <= span.end + epsilon && span.start <= range.source.end + epsilon
        }
    }
}
