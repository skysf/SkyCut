import Foundation

// MARK: - Two snapshots compared: every track, the whole film's properties, texts, shapes, filters and subtitles
//
// What it covers (docs/plans/2026-12-17-edit-receipt.md sections 3, 4.1, 4.2): runs built on both sides, each track matched
// in order (EditRunMatch), a run that left one track for another with its content unchanged (moved to another lane, as a
// cut's sound does when it collides), the output properties that changed (canvas, frame rate, length, the explicit ending,
// the master fader, a lane's fader or hiding, the order of layers by the lanes' own ids, the subtitles' visibility, layout,
// style and highlight; numbers compared as numbers before they are printed), and the items by id (texts, shapes, filters,
// and the cues of both subtitle tracks with their hiding): removed, added, changed, or retimed (a timing change that the
// picture under it does not explain; one that moved with V1's picture is no change, nor one that moved with the code shot's
// moment it is tied to: EditMoments.followed).
// What it doesn't: pairs (EditPairs), words (EditWords), cuts (EditCuts), what the receipt may claim (EditReceipt).

/// A run that left one track for another of the same kind, its content unchanged.
public struct CrossTrackMove: Equatable, Sendable {
    public var beforeTrack: String
    public var before: Int
    public var afterTrack: String
    public var after: Int
}

/// One of the whole film's properties that changed.
public struct OutputChange: Codable, Equatable, Sendable {
    /// canvas, frame_rate, length, ending, master_volume, fader, hidden, layer_order, or a property's name
    /// (`SnapshotOutput.properties`: subtitle_visible, subtitle_style…).
    public var what: String
    /// The lane's name for a lane's own switch (V2, A1); nil for the whole film.
    public var lane: String?
    public var before: String
    public var after: String
}

/// A text, shape, filter or subtitle cue that changed.
public struct ItemChange: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case added, removed, changed, retimed
    }

    public var kind: Kind
    /// text, shape, filter, subtitle (the original track) or translation.
    public var item: String
    public var id: String
    /// Timeline seconds before and after (nil on the side it is not on).
    public var before: SourceSpan?
    public var after: SourceSpan?
}

/// Two snapshots compared.
public struct EditDiff: Equatable, Sendable {
    public var before: EditSnapshot
    public var after: EditSnapshot
    public var tolerances: EditTolerances
    public var tracks: [EditTrackDiff]
    public var crossMoves: [CrossTrackMove]
    public var output: [OutputChange]
    public var items: [ItemChange]
    /// Tied items on their code shot's moment before and after the round that moved with it (EditMoments.followed): their moves
    /// are explained, like what V1's picture carries.
    public var followed: [FollowedItem] = []
    /// What the moments section is compared with (nil with nothing tied: the section makes it for the code shots alone).
    var moments: EditMomentContext?

    public func track(_ id: String) -> EditTrackDiff? { tracks.first { $0.track == id } }

    /// Each followed item's shift, by id.
    public var followedShifts: [String: Double] {
        Dictionary(followed.map { ($0.item, $0.shift) }, uniquingKeysWith: { first, _ in first })
    }

    public static func make(before: EditSnapshot, after: EditSnapshot, tolerances: EditTolerances) -> EditDiff {
        let epsilon = tolerances.epsilon
        let runsBefore = EditRuns.build(before, epsilon: epsilon)
        let runsAfter = EditRuns.build(after, epsilon: epsilon)
        var ids: [String] = after.tracks.map(\.id)
        for track in before.tracks where !ids.contains(track.id) { ids.append(track.id) }
        // What kept to its moment first: its clips are the same runs wherever they are now (on another track too, where they landed), and what
        // moved with it explains the items' own changes.
        let moments = EditMomentContext.ifTied(before: before, after: after, epsilon: epsilon)
        let kept = EditMoments.kept(before: before, after: after, context: moments, epsilon: epsilon)
        let followed = EditMoments.followed(kept, context: moments, epsilon: epsilon)
        let known = EditFollowedRuns(of: kept.filter { $0.now.kind == "clip" }.map { (before: $0.was.item, after: $0.now.item) },
                                     before: (before, runsBefore), after: (after, runsAfter), epsilon: epsilon)
        var tracks = ids.map { id -> EditTrackDiff in
            let shape = after.track(id) ?? before.track(id)!, here = known.tracks[id] ?? EditFollowedRuns.Track()
            return EditRunMatch.diff(track: id, name: shape.name, kind: shape.kind, lane: shape.lane, before: runsBefore[id] ?? [],
                                     after: runsAfter[id] ?? [], known: here.same, left: here.left, came: here.came, epsilon: epsilon)
        }
        let crossMoves = known.laneMoves + moves(across: &tracks, epsilon: epsilon)
        var diff = EditDiff(
            before: before, after: after, tolerances: tolerances, tracks: tracks, crossMoves: crossMoves,
            output: EditOutputDiff.changes(before.output, after.output, epsilon: epsilon), items: [], followed: followed, moments: moments
        )
        diff.items = EditOutputDiff.items(before, after, picture: diff.track("picture:main"), followed: diff.followedShifts, epsilon: epsilon)
        return diff
    }

    /// Runs removed from one track and added to another of the same kind with the same content: moved, not removed and added.
    static func moves(across tracks: inout [EditTrackDiff], epsilon: Double) -> [CrossTrackMove] {
        var result: [CrossTrackMove] = []
        for from in tracks.indices {
            var moved: Set<Int> = []
            for removed in tracks[from].removed {
                let run = tracks[from].before[removed]
                for to in tracks.indices where to != from && tracks[to].kind == tracks[from].kind {
                    guard let position = tracks[to].added.firstIndex(where: { tracks[to].after[$0].sameContent(as: run, epsilon: epsilon) })
                    else { continue }
                    let added = tracks[to].added.remove(at: position)
                    result.append(CrossTrackMove(beforeTrack: tracks[from].track, before: removed, afterTrack: tracks[to].track, after: added))
                    moved.insert(removed)
                    break
                }
            }
            tracks[from].removed.removeAll { moved.contains($0) }
        }
        return result
    }
}

/// The whole film's properties and the items, compared.
enum EditOutputDiff {
    static func changes(_ before: SnapshotOutput, _ after: SnapshotOutput, epsilon: Double) -> [OutputChange] {
        var result: [OutputChange] = []
        func note(_ what: String, lane: String? = nil, _ old: String, _ new: String) {
            if old != new { result.append(OutputChange(what: what, lane: lane, before: old, after: new)) }
        }
        /// Numbers compared as numbers, then printed with as many digits as it takes to tell them apart.
        func note(_ what: String, lane: String? = nil, number old: Double, _ new: Double, beyond tolerance: Double = 0,
                  seconds: Bool = false) {
            guard abs(old - new) > tolerance else { return }
            let (was, now) = distinct(old, new, formats: seconds ? ["%.3f", "%.6f", "%.9f"] : ["%.4g", "%.6g", "%.9g", "%.17g"])
            result.append(OutputChange(what: what, lane: lane, before: was, after: now))
        }
        note("canvas", before.canvas, after.canvas)
        note("frame_rate", number: before.frameRate, after.frameRate)
        note("length", number: before.length, after.length, beyond: epsilon, seconds: true)
        note("ending", number: before.ending, after.ending, beyond: epsilon, seconds: true)
        note("master_volume", number: before.masterVolume, after.masterVolume)
        let old = Dictionary(before.lanes.map { ($0.lane, $0) }, uniquingKeysWith: { first, _ in first })
        for lane in after.lanes {
            guard let was = old[lane.lane] else { continue }
            note("fader", lane: lane.name, number: was.fader, lane.fader)
            note("hidden", lane: lane.name, String(was.hidden), String(lane.hidden))
        }
        // The order by the lanes' own ids (their names are their places: V2 is whichever lane is second), told with the names
        // they had: "V1,V3,V2" after "V1,V2,V3" says the third lane moved up one.
        let common = Set(before.lanes.map(\.lane)).intersection(after.lanes.map(\.lane))
        let orderBefore = before.lanes.map(\.lane).filter(common.contains)
        let orderAfter = after.lanes.map(\.lane).filter(common.contains)
        if orderBefore != orderAfter {
            let name = { (lane: String) in old[lane]?.name ?? lane }
            note("layer_order", orderBefore.map(name).joined(separator: ","), orderAfter.map(name).joined(separator: ","))
        }
        // Whole values compared, then told by the part that differs (a style's outline 3 → 8 sits past its first 200 characters).
        for key in Set(before.properties.keys).union(after.properties.keys).sorted() {
            let was = before.properties[key] ?? "none", now = after.properties[key] ?? "none"
            guard was != now else { continue }
            let told = differing(was, now)
            result.append(OutputChange(what: key, lane: nil, before: told.0, after: told.1))
        }
        return result
    }

    /// Two different texts shown by where they differ: whole when short, else `shortLength` characters from a little before
    /// the first difference, marked with "…".
    static func differing(_ was: String, _ now: String) -> (String, String) {
        guard was.count > shortLength || now.count > shortLength else { return (was, now) }
        let common = zip(was, now).prefix { $0 == $1 }.count
        let from = max(0, common - 40)
        func window(_ text: String) -> String {
            let start = text.index(text.startIndex, offsetBy: min(from, text.count))
            let piece = text[start...].prefix(shortLength)
            return (from > 0 ? "…" : "") + piece + (text.distance(from: start, to: text.endIndex) > shortLength ? "…" : "")
        }
        return (window(was), window(now))
    }

    /// Two different numbers printed so they read different: by the first of `formats` that tells them apart.
    static func distinct(_ old: Double, _ new: Double, formats: [String]) -> (String, String) {
        for format in formats {
            let was = String(format: format, old), now = String(format: format, new)
            if was != now { return (was, now) }
        }
        return (String(describing: old), String(describing: new))
    }

    static let shortLength = 200

    /// Texts, shapes, filters and subtitle cues by id. A timing change equal to how far V1's picture under it moved is no change,
    /// nor one equal to how far the code shot's moment it is tied to moved (`followed`: on it before and after).
    static func items(_ before: EditSnapshot, _ after: EditSnapshot, picture track: EditTrackDiff?, followed: [String: Double] = [:],
                      epsilon: Double) -> [ItemChange] {
        let picture = PictureShifts(track)
        typealias Entry = (item: String, id: String, span: SourceSpan, settings: String)
        func entries(_ snapshot: EditSnapshot) -> [Entry] {
            snapshot.items.map { ($0.kind.rawValue, $0.id, SourceSpan(start: $0.start, end: $0.end), $0.settings) }
                + snapshot.subtitles.map { cue in
                    (cue.track == .original ? "subtitle" : "translation", cue.id, SourceSpan(start: cue.start, end: cue.end),
                     [cue.text, cue.settings, cue.hidden ? "hidden" : "shown", String(cue.stack)].joined(separator: "\u{1}"))
                }
        }
        let old = Dictionary(entries(before).map { ($0.item + ":" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(entries(after).map { ($0.item + ":" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [ItemChange] = []
        for entry in entries(before) where new[entry.item + ":" + entry.id] == nil {
            result.append(ItemChange(kind: .removed, item: entry.item, id: entry.id, before: entry.span, after: nil))
        }
        for entry in entries(after) {
            guard let was = old[entry.item + ":" + entry.id] else {
                result.append(ItemChange(kind: .added, item: entry.item, id: entry.id, before: nil, after: entry.span))
                continue
            }
            if was.settings != entry.settings {
                result.append(ItemChange(kind: .changed, item: entry.item, id: entry.id, before: was.span, after: entry.span))
                continue
            }
            let startShift = entry.span.start - was.span.start, endShift = entry.span.end - was.span.end
            guard abs(startShift) > epsilon || abs(endShift) > epsilon else { continue }
            let whole = abs(startShift - endShift) <= epsilon
            let carried = whole && picture.shift(at: was.span.start, epsilon: epsilon).map { abs($0 - startShift) <= epsilon } == true
            let withMoment = whole && followed[entry.id].map { abs($0 - startShift) <= epsilon } == true
            if !carried && !withMoment {
                result.append(ItemChange(kind: .retimed, item: entry.item, id: entry.id, before: was.span, after: entry.span))
            }
        }
        return result
    }

}

/// V1's unchanged picture runs by their time before the round, and how far each moved, for "how far did V1's picture under
/// this second move" in log time: the items and every other track ask it once per run (a two-hour film has thousands).
struct PictureShifts {
    private var starts: [Double] = [], ends: [Double] = [], shifts: [Double] = []

    init(_ picture: EditTrackDiff?) {
        guard let picture else { return }
        for pair in picture.unchanged {
            let run = picture.before[pair.before]
            starts.append(run.start)
            ends.append(run.end)
            shifts.append(picture.after[pair.after].start - run.start)
        }
    }

    /// The first run (in order) whose span holds `time` (its start within `epsilon`), as a scan from the start would find it.
    /// V1's runs follow each other (a transition overlaps two at most), so the ones still running at `time` sit just
    /// before the last one starting by then.
    func shift(at time: Double, epsilon: Double) -> Double? {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] - epsilon <= time { low = middle + 1 } else { high = middle }
        }
        var found: Int?
        var index = low - 1
        while index >= 0, ends[index] > time {
            found = index
            index -= 1
        }
        return found.map { shifts[$0] }
    }
}
