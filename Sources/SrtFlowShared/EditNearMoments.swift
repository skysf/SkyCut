import Foundation

// MARK: - Items and V1 cuts that sat on a code shot's moment and are off it now (code-shots plan section 9, near_moment)
//
// What it covers: for each moment shown before and after the round (the page's hit too), what sat on it before and isn't on it now,
// each side judged on its own by half a frame (Codex CXSHOTS5 B7): an item tied to it before, by its tied second and offset, wherever
// that second is now (a split's other piece, a clip it was pasted as: EditMomentLineage); an untied clip off V1, text, shape, filter or
// subtitle line, by its start; a V1 cut, by its time. An item that was tied to it and is nowhere on the timeline any more says `gone` (a
// line merged into another keeps one tie: the other's goes with it). An item tied after the round, or moving with one (a tied line's
// translation, a tied narration's lines), is its tie's to judge (off_moment), never here; so is one whose tie went on with another piece
// of it; an untied item deleted is the round's own change, not this. Report only.
// What it doesn't: the moments themselves (EditMoments), ties (EditMomentTies), spots and counts.
// Cost: linear in the items and cuts, and a binary search per moment.

enum EditNearMoments {
    static func find(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, with context: EditMomentContext,
                     half: Double, epsilon: Double) {
        let pairs = context.groups.pairs + context.groups.hits, lineage = context.lineage
        guard !pairs.isEmpty else { return }
        let eligible = candidates(before)
        // What moves with a tied item (a tied line's translations, a tied narration's lines) is its tie's to judge, as the item is.
        let tiedBefore = Set(before.ties.map(\.item) + before.ties.flatMap { $0.followers.map(\.id) })
        let tiedAfter = Set(after.ties.map(\.item) + after.ties.flatMap { $0.followers.map(\.id) })
        let was = EditMoments.times(before)
        var onBefore: [String: [SnapshotTie]] = [:]
        for tie in before.ties where !context.ties.handedOn.contains(tie.item) {
            if let off = EditMoments.off(tie, times: was), abs(off) <= half { onBefore["\(tie.shot)#\(tie.moment)", default: []].append(tie) }
        }
        let cutsBefore = cuts(before)
        let cutsAfter = cuts(after)
        let byClips = Dictionary(cutsAfter.map { ($0.key, $0.at) }, uniquingKeysWith: { first, _ in first })
        let byMedia = Dictionary(grouping: cutsAfter, by: \.media).mapValues { $0.map(\.at) }
        let cutTimes = cutsBefore.enumerated().map { (at: $0.element.at, key: String($0.offset)) }
        var seen: Set<String> = []
        for pair in pairs {
            func near(_ item: String, _ kind: String, gone: Bool? = nil) {
                guard seen.insert("\(item)#\(pair.before.shot.id)#\(pair.before.name)").inserted else { return }
                section.nearMoment.append(NearMomentItem(item: item, kind: kind, shot: pair.after.shot.id, moment: pair.before.name,
                                                         was: pair.before.at, now: pair.after.at, gone: gone))
            }
            for tie in onBefore["\(pair.before.shot.id)#\(pair.before.name)"] ?? [] where !tiedAfter.contains(tie.item) {
                let second = tie.anchor ?? lineage.before[tie.item].map { $0.sourceStart + ((tie.anchorAt ?? $0.start) - $0.start) * $0.speed } ?? 0
                if let holder = lineage.holder(of: tie.item, second: second), let now = lineage.after[holder] {
                    // Its tied second, where it is now: away from the moment plus its offset, it is off it.
                    if !tiedAfter.contains(holder), abs(now.place(of: second) - (pair.after.at + tie.offset)) > half { near(holder, now.kind) }
                } else if let now = lineage.after[tie.item] {
                    near(tie.item, now.kind)   // there, its tied second trimmed out of it
                } else {
                    near(tie.item, tie.kind, gone: true)
                }
            }
            for id in window(eligible, around: pair.before.at, half) where !tiedBefore.contains(id) && !tiedAfter.contains(id) {
                if let now = lineage.after[id], abs(now.start - pair.after.at) > half { near(id, now.kind) }
            }
            for index in window(cutTimes, around: pair.before.at, half).compactMap({ Int($0) }) {
                // The same cut after: between the same two clips, else the same media meeting the same way (one of them split since).
                let cut = cutsBefore[index]
                let now = byClips[cut.key].map { [$0] } ?? byMedia[cut.media] ?? []
                if !now.isEmpty, now.allSatisfy({ abs($0 - pair.after.at) > half }) { near(cut.key, "cut") }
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

    /// What may sit on a moment by its start, in time order: every clip off V1 (code shots aside: they lead), text, shape, filter and
    /// subtitle line (a clip on several tracks: its earliest).
    static func candidates(_ snapshot: EditSnapshot) -> [(at: Double, key: String)] {
        var starts: [String: Double] = [:]
        let shots = Set(snapshot.shots.map(\.id))
        for track in snapshot.tracks where track.lane != "main" {
            for piece in track.pieces where !shots.contains(piece.id) { starts[piece.id] = min(starts[piece.id] ?? .infinity, piece.ownStart) }
        }
        for item in snapshot.items { starts[item.id] = item.start }
        for cue in snapshot.subtitles { starts[cue.id] = cue.start }
        return starts.map { (at: $0.value, key: $0.key) }.sorted { ($0.at, $0.key) < ($1.at, $1.key) }
    }

    /// One of V1's cuts: its time, its two clips, and the media seconds that meet there (a split of either clip keeps them).
    struct Cut {
        var at: Double
        var key: String
        var media: String
    }

    /// V1's cuts, in time order: where one picture meets the next on its seam rule, at the person's own cut (a dissolve widens both sides).
    static func cuts(_ snapshot: EditSnapshot) -> [Cut] {
        guard let track = snapshot.track("picture:main") else { return [] }
        let pieces = track.pieces.sorted { $0.start < $1.start }
        func place(_ asset: String, _ second: Double) -> String { "\(asset)@\((second * 1000).rounded())" }
        return zip(pieces, pieces.dropFirst()).compactMap { left, right in
            guard track.seam.isSeam(gap: right.start - left.end) else { return nil }
            return Cut(at: right.ownStart, key: "\(left.id)|\(right.id)",
                       media: place(left.asset, left.ownSourceEnd) + "|" + place(right.asset, right.ownSourceStart))
        }
    }
}
