import Foundation

// MARK: - Two snapshots compared: every track, the whole film's properties, texts, shapes, filters and subtitles
//
// What it covers (docs/plans/2026-12-17-edit-receipt.md sections 3, 4.1, 4.2): runs built on both sides, each track matched
// in order (EditRunMatch), a run that left one track for another with its content unchanged (moved to another lane, as a
// cut's sound does when it collides), the output properties that changed (canvas, frame rate, length, the explicit ending,
// the master fader, a lane's fader or hiding, the order of layers), and the items by id: removed, added, changed, or retimed
// (a timing change that the picture under it does not explain; one that moved with V1's picture is no change).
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
    /// canvas, frame_rate, length, ending, master_volume, fader, hidden, layer_order.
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
    /// text, shape, filter or subtitle.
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

    public func track(_ id: String) -> EditTrackDiff? { tracks.first { $0.track == id } }

    public static func make(before: EditSnapshot, after: EditSnapshot, tolerances: EditTolerances) -> EditDiff {
        let epsilon = tolerances.epsilon
        let runsBefore = EditRuns.build(before, epsilon: epsilon)
        let runsAfter = EditRuns.build(after, epsilon: epsilon)
        var ids: [String] = after.tracks.map(\.id)
        for track in before.tracks where !ids.contains(track.id) { ids.append(track.id) }
        var tracks = ids.map { id -> EditTrackDiff in
            let shape = after.track(id) ?? before.track(id)!
            return EditRunMatch.diff(track: id, name: shape.name, kind: shape.kind, lane: shape.lane,
                                     before: runsBefore[id] ?? [], after: runsAfter[id] ?? [], epsilon: epsilon)
        }
        let crossMoves = moves(across: &tracks, epsilon: epsilon)
        let picture = tracks.first { $0.track == "picture:main" }
        return EditDiff(
            before: before, after: after, tolerances: tolerances, tracks: tracks, crossMoves: crossMoves,
            output: EditOutputDiff.changes(before.output, after.output, epsilon: epsilon),
            items: EditOutputDiff.items(before, after, picture: picture, epsilon: epsilon)
        )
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
        note("canvas", before.canvas, after.canvas)
        note("frame_rate", number(before.frameRate), number(after.frameRate))
        if abs(before.length - after.length) > epsilon { note("length", seconds(before.length), seconds(after.length)) }
        if abs(before.ending - after.ending) > epsilon { note("ending", seconds(before.ending), seconds(after.ending)) }
        note("master_volume", number(before.masterVolume), number(after.masterVolume))
        let old = Dictionary(before.lanes.map { ($0.lane, $0) }, uniquingKeysWith: { first, _ in first })
        for lane in after.lanes {
            guard let was = old[lane.lane] else { continue }
            note("fader", lane: lane.name, number(was.fader), number(lane.fader))
            note("hidden", lane: lane.name, String(was.hidden), String(lane.hidden))
        }
        let common = Set(before.lanes.map(\.lane)).intersection(after.lanes.map(\.lane))
        let orderBefore = before.lanes.filter { common.contains($0.lane) }
        let orderAfter = after.lanes.filter { common.contains($0.lane) }
        if orderBefore.map(\.lane) != orderAfter.map(\.lane) {
            note("layer_order", orderBefore.map(\.name).joined(separator: ","), orderAfter.map(\.name).joined(separator: ","))
        }
        return result
    }

    /// Texts, shapes, filters and subtitle cues by id. A timing change equal to how far V1's picture under it moved is no change.
    static func items(_ before: EditSnapshot, _ after: EditSnapshot, picture: EditTrackDiff?, epsilon: Double) -> [ItemChange] {
        typealias Entry = (item: String, id: String, span: SourceSpan, settings: String)
        func entries(_ snapshot: EditSnapshot) -> [Entry] {
            snapshot.items.map { ($0.kind.rawValue, $0.id, SourceSpan(start: $0.start, end: $0.end), $0.settings) }
                + snapshot.subtitles.map { ("subtitle", $0.id, SourceSpan(start: $0.start, end: $0.end), $0.text) }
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
            let followed = abs(startShift - endShift) <= epsilon
                && pictureShift(at: was.span.start, in: picture, epsilon: epsilon).map { abs($0 - startShift) <= epsilon } == true
            if !followed { result.append(ItemChange(kind: .retimed, item: entry.item, id: entry.id, before: was.span, after: entry.span)) }
        }
        return result
    }

    /// How far V1's unchanged picture at timeline second `time` (before) moved; nil where V1 changed or has nothing.
    static func pictureShift(at time: Double, in picture: EditTrackDiff?, epsilon: Double) -> Double? {
        guard let picture else { return nil }
        for pair in picture.unchanged {
            let run = picture.before[pair.before]
            if time >= run.start - epsilon, time < run.end { return picture.after[pair.after].start - run.start }
        }
        return nil
    }

    static func number(_ value: Double) -> String { String(format: "%.4g", value) }
    static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }
}
