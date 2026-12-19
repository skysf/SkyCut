import Foundation

// MARK: - What a round did to code shots' moments and to what follows them (code-shots plan section 9)
//
// What it covers: from two snapshots, the receipt's moments section (ReceiptMoments). A shot's pieces are compared as one placement
// across splits, joins and moves (EditMomentGroups): a moment shown before and after moved only when it moved within its shot (a
// render that drew it elsewhere, another speed) by more than half a frame; else it appeared, is gone (no longer in its page, or its
// shot deleted), or is no longer shown (trimmed out of its piece). A movie that knows no moments is unknown, never "none": nothing is
// called new after it nor gone into it. A shot whose page didn't change under another movie key was drawn
// again (another method, another rendering environment, something else in its key), a new clip of the page in its place included: a
// change, never "unchanged" (`EditMomentShots`, EditReceipt). A movie new to its clip drawn with a simpler method than its page asks
// for needs a look. A part render changed only the frames it drew when its movie's receipt proves it kept the rest, byte for byte, of
// the very movie the clip had, and nothing else changed on its run. Ties made, removed or changed (EditMomentTies). Tied items that
// moved themselves by as much as their moment did are explained (`followed`, kept by EditDiff for the moves' and items' explanations),
// and so is each line or translation that moves with one when it did; tied items more than half a frame off their moment plus offset
// are reported with why when it can be told (it would start before 0:00; it would put its voice over another heard voice; its shot was
// drawn again in another rendering environment with this moment moved; the Linkage switch is off), unless they were already off it by
// as much before. Items and V1 cuts that sat on a moment and are off it now (EditNearMoments). "On a moment": within half a frame of
// the project's grid.
// What it doesn't: the values (the App's adapter: EditSnapshotAdapter), spots and counts (EditReceiptSummary, EditReceiptCounts).
// Cost: nothing without code shots or ties; otherwise linear in the shots, ties and items, and a binary search per moment.

public enum EditMoments {
    /// Half a frame of the project's grid.
    public static func halfFrame(_ snapshot: EditSnapshot) -> Double { 0.5 / max(1, snapshot.output.frameRate) }

    /// Each shot's moments by name, at their times through its own piece (shown or not), its page's hit too: what ties can name.
    static func times(_ snapshot: EditSnapshot) -> [String: [String: Double]] {
        var result: [String: [String: Double]] = [:]
        for shot in snapshot.shots {
            guard let moments = shot.moments else { continue }
            var names: [String: Double] = [:]
            for moment in moments + (shot.hit.map { [$0] } ?? []) where names[moment.name] == nil { names[moment.name] = moment.at }
            result[shot.id] = names
        }
        return result
    }

    /// How far a tie's anchor sits from its moment plus its offset (nil: its anchor or its moment isn't known).
    static func off(_ tie: SnapshotTie, times: [String: [String: Double]]) -> Double? {
        guard let anchor = tie.anchorAt, let moment = times[tie.shot]?[tie.moment] else { return nil }
        return anchor - (moment + tie.offset)
    }

    /// Tied items that moved with their moment: tied to the same moment of the same shot by the same offset before and after, on it both
    /// times, and the item itself moved whole, by as much as its moment (one tied again where it stands followed nothing: Codex CXSHOTS5
    /// B10); and what moves with it (a line, a translation) that was there before and moved as much.
    static func followed(_ diff: EditDiff) -> [FollowedItem] {
        let before = diff.before, after = diff.after, epsilon = diff.tolerances.epsilon
        guard !before.ties.isEmpty, !after.ties.isEmpty else { return [] }
        let half = halfFrame(after), was = times(before), now = times(after)
        let groups = EditMomentGroups(before: before.shots, after: after.shots, epsilon: epsilon)
        let earlier = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let lines = (before: spans(before), after: spans(after))
        var result: [String: FollowedItem] = [:]
        for tie in after.ties {
            guard let old = earlier[tie.item], groups.sameMoment(old, tie), abs(old.offset - tie.offset) <= epsilon,
                  let offBefore = off(old, times: was), let offAfter = off(tie, times: now),
                  abs(offBefore) <= half, abs(offAfter) <= half,
                  let from = was[old.shot]?[old.moment], let to = now[tie.shot]?[tie.moment] else { continue }
            let shift = tie.start - old.start
            guard abs(shift) > epsilon, abs((tie.end - old.end) - shift) <= epsilon, abs((to - from) - shift) <= epsilon else { continue }
            result[tie.item] = FollowedItem(item: tie.item, kind: tie.kind, moment: tie.moment, shift: shift)
            for follower in tie.followers where result[follower.id] == nil {
                guard let a = lines.before[follower.id], let b = lines.after[follower.id], abs((b.start - a.start) - shift) <= epsilon,
                      abs((b.end - a.end) - shift) <= epsilon else { continue }
                result[follower.id] = FollowedItem(item: follower.id, kind: follower.kind, moment: tie.moment, shift: shift)
            }
        }
        return result.values.sorted { $0.item < $1.item }
    }

    /// Every subtitle line's and translation's span, by id.
    private static func spans(_ snapshot: EditSnapshot) -> [String: SourceSpan] {
        Dictionary(snapshot.subtitles.map { ($0.id, SourceSpan(start: $0.start, end: $0.end)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The section for a round, nil when neither side has a code shot or a tie, or nothing in it is there.
    public static func section(_ diff: EditDiff) -> ReceiptMoments? {
        let before = diff.before, after = diff.after
        guard !(before.shots.isEmpty && after.shots.isEmpty && before.ties.isEmpty && after.ties.isEmpty) else { return nil }
        let epsilon = diff.tolerances.epsilon, half = halfFrame(after)
        var section = ReceiptMoments()
        let groups = EditMomentGroups(before: before.shots, after: after.shots, epsilon: epsilon)
        // The page's hit is no moment of its list: only what is tied to it or sits on it is told (EditNearMoments, offMoments).
        let pairs = groups.pairs + groups.hits
        compareMoments(&section, groups, half: half)
        compareDrawings(&section, diff: diff, groups: groups)
        section.followed = diff.followed
        let items = (before: EditMomentItems(before), after: EditMomentItems(after))
        let ties = EditMomentTies(before: before, after: after, items: items, groups: groups, epsilon: epsilon)
        section.ties = ties.changes
        offMoments(&section, before: before, after: after, groups: groups, pairs: pairs, half: half, epsilon: epsilon)
        EditNearMoments.find(&section, before: before, after: after, items: items, pairs: pairs, handedOn: ties.handedOn, half: half,
                             epsilon: epsilon)
        return section.isEmpty ? nil : section
    }

    /// The moments pages declare: moved within their shot, appeared, gone or no longer shown.
    private static func compareMoments(_ section: inout ReceiptMoments, _ groups: EditMomentGroups, half: Double) {
        for pair in groups.pairs where abs(pair.shift) > half {
            section.moved.append(MovedMoment(shot: pair.after.shot.id, moment: pair.after.name, from: pair.before.at, to: pair.after.at))
        }
        // New and gone are claims about the other side, so every piece there must know its moments (a new or deleted shot has none).
        for now in groups.found where groups.groups[now.group].before.allSatisfy({ $0.moments != nil }) {
            section.appeared.append(PlacedMoment(shot: now.shot.id, moment: now.name, at: now.at))
        }
        for was in groups.lost {
            func here(_ shot: SnapshotShot) -> SnapshotMoment? { shot.moments?.first { $0.name == was.name } }
            let after = groups.groups[was.group].after, holders = after.filter { here($0) != nil }
            // Still in the page and shown by no piece: trimmed out, at where it would be (in its own clip, else in the first piece). Shown
            // by a piece that was matched with another copy of it, or in no piece's page any more: gone.
            if let holder = holders.first(where: { $0.id == was.shot.id }) ?? (holders.contains { here($0)!.shown } ? nil : holders.first) {
                section.notShown.append(PlacedMoment(shot: holder.id, moment: was.name, at: here(holder)!.at))
            } else if after.allSatisfy({ $0.moments != nil }) {
                section.gone.append(PlacedMoment(shot: was.shot.id, moment: was.name, at: was.at))
            }
        }
        section.moved.sort { ($0.to, $0.shot, $0.moment) < ($1.to, $1.shot, $1.moment) }
        for list in [\ReceiptMoments.appeared, \.gone, \.notShown] {
            section[keyPath: list].sort { ($0.at, $0.shot, $0.moment) < ($1.at, $1.shot, $1.moment) }
        }
    }

    /// Shots drawn again, simpler drawings and part renders.
    private static func compareDrawings(_ section: inout ReceiptMoments, diff: EditDiff, groups: EditMomentGroups) {
        guard !diff.after.shots.isEmpty else { return }
        let epsilon = diff.tolerances.epsilon, known = Set(diff.before.shots.map(\.movie))
        let shots = EditMomentShots(diff), alone = redrawnAlone(diff), matched = shots.matched(diff)
        for shot in diff.after.shots {
            let span = SourceSpan(start: shot.start, end: shot.end), same = shots.before[shot.id]
            let origins = shots.origins(of: shot, placed: groups.earlier(of: shot.id), matched: matched[shot.id] ?? [])
            if let other = origins.first(where: { $0.page == shot.page && $0.movie != nil && shot.movie != nil && $0.movie != shot.movie }) {
                section.drawnAgain.append(DrawnShot(shot: shot.id, track: shot.track, at: span, why: why(other, shot)))
            }
            // A simpler drawing is news when its movie is new to the film (drawn or added this round), not when a copy of it is.
            if let method = shot.method, method.steppedDown, !known.contains(shot.movie) {
                section.steppedDown.append(DrawnShot(shot: shot.id, track: shot.track, at: span, used: method.used,
                                                     wanted: method.wanted, reason: method.why))
            }
            // A part render: the same clip, its movie proven to keep the frames of the very movie it had (the App's EditAssetKeys), and
            // neither moved nor otherwise changed.
            if let same, same.page != shot.page, let composite = shot.composite, let digest = same.movieDigest, composite.base == digest,
               abs(same.start - shot.start) <= epsilon, abs(same.end - shot.end) <= epsilon,
               abs(same.sourceStart - shot.sourceStart) <= epsilon, abs(same.speed - shot.speed) < 1e-9, alone.contains(shot.id) {
                let redrawn = timeline(composite.redrawn, in: shot)
                section.partRenders.append(PartRender(shot: shot.id, track: shot.track, redrawn: redrawn,
                                                      kept: complement(redrawn, within: span)))
            }
        }
    }

    /// Why a page's movie is another one, as far as both records say: another method, another environment, else something else in its key.
    static func why(_ old: SnapshotShot, _ new: SnapshotShot) -> DrawnShot.Why {
        if let was = old.method?.used, let now = new.method?.used, was != now { return .anotherMethod }
        return !old.environment.isEmpty && !new.environment.isEmpty && old.environment != new.environment ? .anotherSystem : .other
    }

    /// The clips whose run changed by its frames alone: one piece, the same before and after, its settings, edges and level as they were,
    /// not changed by a neighbour's transition. Anything else changed on it, and the whole shot changed (contract 5).
    static func redrawnAlone(_ diff: EditDiff) -> Set<String> {
        var alone: Set<String> = []
        for track in diff.tracks where track.kind == .picture {
            for change in track.changed where !change.byNeighbour {
                let before = track.before[change.before], after = track.after[change.after]
                if after.pieces.count == 1, before.pieces == after.pieces, before.settings == after.settings, before.head == after.head,
                   before.tail == after.tail, before.level == after.level { alone.insert(after.pieces[0]) }
            }
        }
        return alone
    }

    /// Page-second spans as the piece shows them on the timeline (clipped to it), in order.
    static func timeline(_ spans: [SourceSpan], in shot: SnapshotShot) -> [SourceSpan] {
        spans.compactMap { span -> SourceSpan? in
            let from = max(span.start, shot.sourceStart), to = min(span.end, shot.sourceEnd)
            guard to > from else { return nil }
            return SourceSpan(start: shot.timelineTime(atSource: from), end: shot.timelineTime(atSource: to))
        }.sorted { $0.start < $1.start }
    }

    /// What of `span` the sorted `spans` leave.
    static func complement(_ spans: [SourceSpan], within span: SourceSpan) -> [SourceSpan] {
        var result: [SourceSpan] = []
        var cursor = span.start
        for piece in spans {
            if piece.start > cursor { result.append(SourceSpan(start: cursor, end: min(piece.start, span.end))) }
            cursor = max(cursor, piece.end)
        }
        if cursor < span.end { result.append(SourceSpan(start: cursor, end: span.end)) }
        return result.filter { $0.end > $0.start }
    }

    /// Tied items off their moment plus offset by more than half a frame, and why when it can be told; never one that was already off it
    /// by as much before the round (nothing new). One that was on it before is told however little it moved off (Codex CXSHOTS5 B7).
    private static func offMoments(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, groups: EditMomentGroups,
                                   pairs: [MomentPair], half: Double, epsilon: Double) {
        guard !after.ties.isEmpty else { return }
        let now = times(after), was = times(before)
        let earlier = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let moved = Set(pairs.filter { abs($0.shift) > half }.map { "\($0.after.shot.id)#\($0.after.name)" })
        let elsewhere = Set(section.drawnAgain.filter { $0.why == .anotherSystem }.map(\.shot))
        for tie in after.ties {
            guard let off = off(tie, times: now), abs(off) > half, let at = tie.anchorAt else { continue }
            if let old = earlier[tie.item], groups.sameMoment(old, tie), abs(old.offset - tie.offset) <= epsilon, let offBefore = Self.off(old, times: was), abs(offBefore) > half,
               abs(offBefore - off) <= half { continue }
            let why = reason(tie, off: off, voices: after.voices, linkage: after.linkage, epsilon: epsilon,
                             recovered: elsewhere.contains(tie.shot) && moved.contains("\(tie.shot)#\(tie.moment)"))
            section.offMoment.append(OffMomentItem(item: tie.item, kind: tie.kind, shot: tie.shot, moment: tie.moment, offBy: off,
                                                   at: at, why: why?.rawValue))
        }
        section.offMoment.sort { ($0.at, $0.item) < ($1.at, $1.item) }
    }

    /// Why a tied item isn't on its moment, when the receipt can tell: following it would start it before 0:00, or put its voice
    /// over another heard voice; its shot was drawn again in another rendering environment with this moment moved (a recovery never
    /// moves an item); the Linkage switch is off. Nil otherwise.
    static func reason(_ tie: SnapshotTie, off: Double, voices: [SnapshotVoice], linkage: Bool?, epsilon: Double,
                       recovered: Bool) -> SpotReason.OffMoment? {
        let start = tie.start - off, end = tie.end - off
        if start < -epsilon { return .beforeStart }
        if tie.voice, voices.contains(where: { $0.id != tie.item && start < $0.end - epsilon && $0.start < end - epsilon }) {
            return .voiceOverVoice
        }
        if recovered { return .otherSystem }
        if linkage == false { return .linkageOff }
        return nil
    }
}
