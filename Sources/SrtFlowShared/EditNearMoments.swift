import Foundation

// MARK: - Items and V1 cuts that sat on a code shot's moment and are off it now (code-shots plan section 9, near_moment)
//
// What it covers: for each moment shown before and after the round, what sat on it before (a tied item by its anchor, an untied clip
// off V1, text, shape, filter or subtitle line by its start, a V1 cut by its time, each within half a frame) and isn't on it now:
// it moved by another amount than the moment did, or, tied to it before, it is gone (a line merged into another keeps one tie: the
// other's goes with it). An item tied after the round, or moving with one (a tied line's translation, a tied narration's lines), is
// its tie's to judge (off_moment), never here; an untied item deleted is the round's own change, not this. Report only.
// What it doesn't: the moments themselves (EditMoments), spots and counts.
// Cost: linear in the items and cuts, and a binary search per moment.

enum EditNearMoments {
    struct Placed {
        var kind: String
        var start: Double
    }

    static func find(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, families: EditMoments.Families,
                     half: Double) {
        guard families.before.contains(where: { $0.moments?.contains(where: \.shown) == true }) else { return }
        let itemsBefore = placed(before), itemsAfter = placed(after)
        let starts = itemsBefore.map { (at: $0.value.start, key: $0.key) }.sorted { ($0.at, $0.key) < ($1.at, $1.key) }
        // What moves with a tied item (a tied line's translations, a tied narration's lines) is its tie's to judge, as the item is.
        let tiedBefore = Set(before.ties.map(\.item) + before.ties.flatMap { $0.followers.map(\.id) })
        let tiedAfter = Set(after.ties.map(\.item) + after.ties.flatMap { $0.followers.map(\.id) })
        let was = EditMoments.times(before)
        var onBefore: [String: [String]] = [:]
        for tie in before.ties {
            if let off = EditMoments.off(tie, times: was), abs(off) <= half { onBefore["\(tie.shot)#\(tie.moment)", default: []].append(tie.item) }
        }
        let cutsBefore = cuts(before).sorted { ($0.at, $0.key) < ($1.at, $1.key) }
        let cutTimes = Dictionary(cutsBefore.map { ($0.key, $0.at) }, uniquingKeysWith: { first, _ in first })
        let cutsAfter = Dictionary(cuts(after).map { ($0.key, $0.at) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        for old in families.before {
            let shownAfter = families.shownAfter(old)
            for moment in old.moments ?? [] where moment.shown {
                guard let now = shownAfter[moment.name] else { continue }
                let delta = now.at - moment.at
                func near(_ item: String, _ kind: String, gone: Bool? = nil) {
                    guard seen.insert("\(item)#\(old.id)#\(moment.name)").inserted else { return }
                    section.nearMoment.append(NearMomentItem(item: item, kind: kind, shot: now.shot, moment: moment.name, was: moment.at,
                                                             now: now.at, gone: gone))
                }
                var candidates = onBefore["\(old.id)#\(moment.name)"] ?? []
                candidates += window(starts, around: moment.at, half).filter { !tiedBefore.contains($0) }
                for id in candidates where !tiedAfter.contains(id) {
                    guard let earlier = itemsBefore[id] else { continue }
                    if let later = itemsAfter[id] {
                        if abs((later.start - earlier.start) - delta) > half { near(id, later.kind) }
                    } else if tiedBefore.contains(id) {
                        near(id, earlier.kind, gone: true)
                    }
                }
                for key in window(cutsBefore, around: moment.at, half) {
                    guard let at = cutsAfter[key], let earlier = cutTimes[key],
                          abs((at - earlier) - delta) > half else { continue }
                    near(key, "cut")
                }
            }
        }
        section.nearMoment.sort { ($0.now, $0.item) < ($1.now, $1.item) }
    }

    /// The keys of the entries within `half` of `time` (`entries` sorted by time).
    static func window(_ entries: [(at: Double, key: String)], around time: Double, _ half: Double) -> [String] {
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].at < time - half { low = middle + 1 } else { high = middle }
        }
        var keys: [String] = []
        while low < entries.count, entries[low].at <= time + half {
            keys.append(entries[low].key)
            low += 1
        }
        return keys
    }

    /// Every clip off V1 (code shots aside: they lead), text, shape, filter and subtitle line with its start (a clip on several
    /// tracks: its earliest).
    static func placed(_ snapshot: EditSnapshot) -> [String: Placed] {
        var result: [String: Placed] = [:]
        let shots = Set(snapshot.shots.map(\.id))
        for track in snapshot.tracks where track.lane != "main" {
            for piece in track.pieces where !shots.contains(piece.id) && (result[piece.id].map({ piece.start < $0.start }) ?? true) {
                result[piece.id] = Placed(kind: "clip", start: piece.start)
            }
        }
        for item in snapshot.items { result[item.id] = Placed(kind: item.kind.rawValue, start: item.start) }
        for cue in snapshot.subtitles { result[cue.id] = Placed(kind: cue.track == .original ? "subtitle" : "translation", start: cue.start) }
        return result
    }

    /// V1's cuts: where one picture meets the next on its seam rule, named by the two clips.
    static func cuts(_ snapshot: EditSnapshot) -> [(at: Double, key: String)] {
        guard let track = snapshot.track("picture:main") else { return [] }
        let pieces = track.pieces.sorted { $0.start < $1.start }
        return zip(pieces, pieces.dropFirst()).compactMap { left, right in
            track.seam.isSeam(gap: right.start - left.end) ? (at: right.start, key: "\(left.id)|\(right.id)") : nil
        }
    }
}
