import Foundation

// MARK: - The receipt's smaller parts: run changes, subtitles, frame rates, spots, what could not be checked, the summary
//
// What it covers (docs/plans/2026-12-17-edit-receipt.md section 3): each run that changed with its times before and after;
// subtitle cues whose heard words changed and whose text no longer matches them (less than half of a cue's letters and
// digits are among them; music and effects without words count as wordless, speech without words leaves the cue
// unchecked and named; dropped if it proves noisy, risk 7); material added
// this round whose frame rate doesn't fit the project's; the spots (edited spans and findings padded by a second each side,
// merged, in order); the list of what could not be checked and why; the one-line summary.
// What it doesn't: assembly (EditReceipt), the findings themselves (EditPairs, EditWords, EditCuts).

/// One run that changed, with its times.
public struct RunChangeEntry: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case removed, added, changed, reordered
        case changedByNeighbour = "changed_by_neighbour"
        case movedLane = "moved_lane"
    }

    public var kind: Kind
    public var track: String
    public var clip: String
    public var file: String
    /// Timeline seconds before and after; media seconds before and after.
    public var before: SourceSpan?
    public var after: SourceSpan?
    public var sourceBefore: SourceSpan?
    public var sourceAfter: SourceSpan?
    /// For a change by its neighbour: the clip whose transition changed it.
    public var neighbour: String?
    /// A code shot's part render that kept the frames of the movie the clip had before the round (EditMoments): only these timeline
    /// seconds were drawn again; the rest of the run is byte for byte what it was. nil for every other change.
    public var redrawn: [SourceSpan]? = nil
}

/// A subtitle cue in an edited span whose text no longer matches the words heard there.
public struct SubtitleMismatch: Codable, Equatable, Sendable {
    public var cue: String
    public var at: SourceSpan
    public var text: String
    public var heard: String
}

/// Material added this round whose frame rate doesn't fit the project's.
public struct FrameRateMismatch: Codable, Equatable, Sendable {
    public var clip: String
    public var file: String
    public var at: SourceSpan
    public var frameRate: Double
    public var projectFrameRate: Double
}

/// A short stretch of the film to watch, and why.
public struct Spot: Codable, Equatable, Sendable {
    public var from: Double
    public var to: Double
    /// Why, in English, for the AI: the text of each of `marks`.
    public var reasons: [String]
    /// Why, as kinds (EditReceiptKinds) the App says in the person's language, each with the change's own time; not in the JSON.
    public var marks: [SpotMark] = []

    public init(from: Double, to: Double, reasons: [String], marks: [SpotMark] = []) {
        self.from = from
        self.to = to
        self.reasons = reasons
        self.marks = marks
    }

    /// The reasons' kinds, in the order they were listed.
    public var kinds: [SpotReason] { marks.map(\.reason) }

    private enum CodingKeys: String, CodingKey {
        case from, to, reasons
    }
}

/// One reason a spot is listed, and the change's own time: timeline seconds after the round, unpadded, clamped to the film.
public struct SpotMark: Equatable, Sendable {
    public var reason: SpotReason
    public var at: Double

    public init(reason: SpotReason, at: Double) {
        self.reason = reason
        self.at = at
    }
}

enum EditReceiptParts {
    /// `partRenders`: code shots whose change is only the frames a part render drew (their entries say which).
    static func runChanges(_ diff: EditDiff, partRenders: [PartRender] = []) -> [RunChangeEntry] {
        var result: [RunChangeEntry] = []
        func entry(_ kind: RunChangeEntry.Kind, _ track: EditTrackDiff, before: EditRun?, after: EditRun?) -> RunChangeEntry {
            RunChangeEntry(kind: kind, track: track.name, clip: (after ?? before)!.pieces[0], file: (after ?? before)!.file,
                           before: before.map { SourceSpan(start: $0.start, end: $0.end) }, after: after.map { SourceSpan(start: $0.start, end: $0.end) },
                           sourceBefore: before.map { SourceSpan(start: $0.sourceStart, end: $0.sourceEnd) },
                           sourceAfter: after.map { SourceSpan(start: $0.sourceStart, end: $0.sourceEnd) }, neighbour: nil)
        }
        for track in diff.tracks {
            for index in track.removed { result.append(entry(.removed, track, before: track.before[index], after: nil)) }
            for index in track.added { result.append(entry(.added, track, before: nil, after: track.after[index])) }
            for pair in track.reordered { result.append(entry(.reordered, track, before: track.before[pair.before], after: track.after[pair.after])) }
            for change in track.changed {
                var item = entry(change.byNeighbour ? .changedByNeighbour : .changed, track, before: track.before[change.before],
                                 after: track.after[change.after])
                if change.byNeighbour { item.neighbour = neighbour(of: change.after, in: track) }
                if let part = narrowed(track.before[change.before], track.after[change.after], partRenders) { item.redrawn = part.redrawn }
                result.append(item)
            }
        }
        for move in diff.crossMoves {
            guard let from = diff.track(move.beforeTrack), let to = diff.track(move.afterTrack) else { continue }
            var item = entry(.movedLane, to, before: from.before[move.before], after: to.after[move.after])
            item.track = "\(from.name) → \(to.name)"
            result.append(item)
        }
        return result.sorted { ($0.after?.start ?? $0.before?.start ?? 0) < ($1.after?.start ?? $1.before?.start ?? 0) }
    }

    /// The part render a changed run is (the same single code shot before and after, narrowed by EditMoments), else nil.
    static func narrowed(_ before: EditRun, _ after: EditRun, _ partRenders: [PartRender]) -> PartRender? {
        guard !partRenders.isEmpty, before.pieces.count == 1, before.pieces == after.pieces else { return nil }
        return partRenders.first { $0.shot == after.pieces[0] }
    }

    /// The adjacent run with a transition at the shared edge: the clip whose change changed this one.
    static func neighbour(of index: Int, in track: EditTrackDiff) -> String? {
        let run = track.after[index]
        if run.head.transition > 0, index > 0 { return track.after[index - 1].pieces.last }
        if run.tail.transition > 0, index + 1 < track.after.count { return track.after[index + 1].pieces.first }
        return nil
    }

    /// Cues whose heard words changed this round (the cue moved, or the sound under it did) and whose text now matches less
    /// than half of the words heard in its window, and the cues where something changed but speech under them has no word
    /// data (unchecked: the receipt names them). Music and effects without words never stop a cue from being checked.
    static func subtitleMismatches(_ diff: EditDiff, moves: [MovedRuns], words: WordRevision)
        -> (found: [SubtitleMismatch], unchecked: [SnapshotCue]) {
        let soundsBefore = diff.tracks.filter { $0.kind == .sound }.flatMap { $0.before.filter(\.isActive) }
        let soundsAfter = diff.tracks.filter { $0.kind == .sound }.flatMap { $0.after.filter(\.isActive) }
        // Where the sound changed this round: a cue there, or a cue itself changed, is one whose words may have changed.
        let changed = diff.tracks.filter { $0.kind == .sound }.flatMap { $0.spans.map(\.after) }
            + moves.filter { $0.kind == .sound }.map(\.after)
        let touchedCues = Set(diff.items.filter { $0.item == "subtitle" }.map(\.id))
        // The original track only (a translation never matches the words heard), and only the cues drawn.
        let old = Dictionary(diff.before.subtitles.filter { $0.track == .original }.map { ($0.id, $0) },
                             uniquingKeysWith: { first, _ in first })
        var result: [SubtitleMismatch] = []
        var unchecked: [SnapshotCue] = []
        for cue in diff.after.subtitles where cue.track == .original && !cue.hidden {
            let window = SourceSpan(start: cue.start, end: cue.end)
            guard let now = heard(in: window, runs: soundsAfter, words: words) else {
                if touchedCues.contains(cue.id) || changed.contains(where: { $0.start <= window.end && window.start <= $0.end }) {
                    unchecked.append(cue)
                }
                continue
            }
            let was = old[cue.id].flatMap { heard(in: SourceSpan(start: $0.start, end: $0.end), runs: soundsBefore, words: words) }
            guard was != now, matchingShare(cue.text, EditWords.joined(now)) < 0.5 else { continue }
            result.append(SubtitleMismatch(cue: cue.id, at: window, text: cue.text, heard: EditWords.joined(now)))
        }
        return (result, unchecked)
    }

    /// The words heard in a timeline window, in order (raw midpoints inside it); nil when sound that may carry words plays
    /// there without word data. Music, effects, ambience and objects without words are wordless, not unknown.
    static func heard(in window: SourceSpan, runs: [EditRun], words: WordRevision) -> [String]? {
        var found: [(Double, String)] = []
        for run in runs where run.start < window.end && window.start < run.end {
            guard let index = words.assets[run.asset] else {
                if run.mayCarryWords { return nil }
                continue
            }
            let from = run.sourceTime(atTimeline: max(window.start, run.start)), to = run.sourceTime(atTimeline: min(window.end, run.end))
            var probe = run
            probe.sourceStart = from
            probe.start = max(window.start, run.start)
            probe.end = min(window.end, run.end)
            if !EditWords.missing(probe, side: "after", words: words).isEmpty {
                if run.mayCarryWords { return nil }
                continue
            }
            var position = EditWords.firstIndex(in: index.words) { $0.start >= from - 60 }
            while position < index.words.count, index.words[position].start < to {
                let word = index.words[position]
                if word.midpoint >= from, word.midpoint < to { found.append((run.timelineTime(atSource: word.midpoint), word.text)) }
                position += 1
            }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// The share of the cue's letters and digits found among the heard words' (as a multiset, case folded).
    static func matchingShare(_ cue: String, _ heard: String) -> Double {
        func characters(_ text: String) -> [Character] {
            text.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
        }
        let wanted = characters(cue)
        guard !wanted.isEmpty else { return 1 }
        var pool: [Character: Int] = [:]
        for character in characters(heard) { pool[character, default: 0] += 1 }
        var matched = 0
        for character in wanted where (pool[character] ?? 0) > 0 {
            pool[character]! -= 1
            matched += 1
        }
        return Double(matched) / Double(wanted.count)
    }

    static func frameRateMismatches(_ diff: EditDiff) -> [FrameRateMismatch] {
        let project = diff.after.output.frameRate
        let oldAssets = Set(diff.tracks.filter { $0.kind == .picture }.flatMap(\.before).map(\.asset))
        var result: [FrameRateMismatch] = []
        for track in diff.tracks where track.kind == .picture {
            for index in track.added {
                let run = track.after[index]
                guard let rate = run.frameRate, rate > 0, !oldAssets.contains(run.asset), !fits(rate, into: project) else { continue }
                result.append(FrameRateMismatch(clip: run.pieces[0], file: run.file, at: SourceSpan(start: run.start, end: run.end),
                                                frameRate: rate, projectFrameRate: project))
            }
        }
        return result
    }

    /// One rate fits another when one is a whole multiple of the other (24 into 24, 30 into 60, 60 into 30); 29.97 or 25
    /// into 30 does not.
    static func fits(_ rate: Double, into project: Double) -> Bool {
        guard rate > 0, project > 0 else { return true }
        for ratio in [project / rate, rate / project] where ratio >= 1 {
            if abs(ratio - ratio.rounded()) <= 0.0005 * ratio { return true }
        }
        return false
    }
}
