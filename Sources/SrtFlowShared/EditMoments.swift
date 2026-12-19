import Foundation

// MARK: - What a round did to code shots' moments and to what follows them (code-shots plan section 9)
//
// What it covers: from two snapshots, the receipt's moments section (ReceiptMoments). A shot's pieces are compared as one across splits,
// joins and moves (EditMomentGroups): a moment shown before and after moved only when it moved within its shot (a render that drew it
// elsewhere, another speed) and on the film, by more than half a frame each; else it appeared, is gone (no longer in its page, or its
// shot deleted), or is no longer shown (trimmed out of its piece). A movie that knows no moments is unknown, never "none": nothing is
// called new after it nor gone into it. A shot whose page didn't change under another movie key was drawn again (another method, another
// rendering environment, something else in its key), a new clip of the page in its place included: a change, never "unchanged"
// (`EditMomentShots`, EditReceipt). A movie new to the film drawn with a simpler method than its page asks for needs a look. A part
// render changed only the frames it drew when its movie's receipt proves it kept the rest, byte for byte, of the very movie the clip
// had, and nothing else changed on its run. Ties made, removed or changed (EditMomentTies). Tied items that moved themselves by as much
// as their moment did are explained (`followed`, kept by EditDiff for the moves' and items' explanations), and so is each line or
// translation that moves with one when it did; tied items more than half a frame off their moment plus offset are reported with why when
// it can be told (it would start before 0:00; it would put its voice over another heard voice; its shot was drawn again in another
// rendering environment with this moment moved; the Linkage switch is off), unless they were already off it by as much before. Items and
// V1 cuts that sat on a moment and are off it now (EditNearMoments). "On a moment": within half a frame of the project's grid.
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

    /// A tied item's tie before and after, and how far it and its moment moved.
    typealias Kept = (was: SnapshotTie, now: SnapshotTie, shift: Double)

    /// Tied items that kept to their moment, and how far both moved (0: they stayed): tied to the same moment of the same shot by the same
    /// offset before and after (the item, or the one whose tied second it took over: EditMomentTies.earlier), on it both times, and the item
    /// itself moved whole, by as much as its moment (one tied again where it stands followed nothing: Codex CXSHOTS5 B10). Asked before the
    /// runs are matched: the tie proves who a clip is, wherever it is now (EditFollowedRuns).
    static func kept(before: EditSnapshot, after: EditSnapshot, context: EditMomentContext?, epsilon: Double) -> [Kept] {
        guard let context, !context.ties.earlier.isEmpty else { return [] }
        let half = halfFrame(after), was = times(before), now = times(after)
        return after.ties.compactMap { tie -> Kept? in
            guard let old = context.ties.earlier[tie.item], context.groups.sameMoment(old, tie), abs(old.offset - tie.offset) <= epsilon,
                  let offBefore = off(old, times: was), let offAfter = off(tie, times: now), abs(offBefore) <= half, abs(offAfter) <= half,
                  let from = was[old.shot]?[old.moment], let to = now[tie.shot]?[tie.moment] else { return nil }
            // A half of a line is measured by its tied second; everything else by both its ends.
            let lineHalf = tie.kind == "subtitle" && tie.item != old.item
            let moved = lineHalf ? tie.anchorAt.flatMap { at in old.anchorAt.map { at - $0 } }
                : context.lineage.displacement(of: tie.item, since: old.item)
            guard let shift = moved, abs((to - from) - shift) <= epsilon else { return nil }
            return (old, tie, shift)
        }
    }

    /// The ones of them that moved with it, and what moves with each (a line, a translation) that was there before and moved as much.
    static func followed(_ kept: [Kept], context: EditMomentContext?, epsilon: Double) -> [FollowedItem] {
        var result: [String: FollowedItem] = [:]
        for (_, tie, shift) in kept where abs(shift) > epsilon {
            result[tie.item] = FollowedItem(item: tie.item, kind: tie.kind, moment: tie.moment, shift: shift)
            for follower in tie.followers where result[follower.id] == nil {
                guard let along = context?.lineage.displacement(of: follower.id, since: follower.id), abs(along - shift) <= epsilon else { continue }
                result[follower.id] = FollowedItem(item: follower.id, kind: follower.kind, moment: tie.moment, shift: shift, with: tie.item)
            }
        }
        return result.values.sorted { $0.item < $1.item }
    }

    /// The section for a round, nil when neither side has a code shot or a tie, or nothing in it is there.
    public static func section(_ diff: EditDiff) -> ReceiptMoments? {
        guard let context = diff.moments ?? EditMomentContext(before: diff.before, after: diff.after, epsilon: diff.tolerances.epsilon) else { return nil }
        let epsilon = diff.tolerances.epsilon, half = halfFrame(diff.after)
        var section = ReceiptMoments()
        compareMoments(&section, context.groups, half: half)
        compareDrawings(&section, diff: diff, groups: context.groups)
        section.ties = context.ties.changes
        section.followed = diff.followed
        offMoments(&section, before: diff.before, after: diff.after, with: context, half: half, epsilon: epsilon)
        EditNearMoments.find(&section, before: diff.before, after: diff.after, with: context, half: half, epsilon: epsilon)
        return section.isEmpty ? nil : section
    }

    /// The moments pages declare: moved, appeared, gone or no longer shown. The page's hit is in none of these lists: only what is tied to
    /// it or sits on it is told (offMoments, EditNearMoments).
    private static func compareMoments(_ section: inout ReceiptMoments, _ groups: EditMomentGroups, half: Double) {
        for pair in groups.pairs where pair.moved(half) {
            section.moved.append(MovedMoment(shot: pair.after.shot.id, moment: pair.after.name, from: pair.before.at, to: pair.after.at))
        }
        // New and gone are claims about the other side, so every piece there must know its moments (a new or deleted shot has none).
        for now in groups.found where groups.groups[now.group].before.allSatisfy({ $0.moments != nil }) {
            section.appeared.append(PlacedMoment(shot: now.shot.id, moment: now.name, at: now.at))
        }
        for was in groups.lost {
            func here(_ shot: SnapshotShot) -> SnapshotMoment? { shot.moments?.first { $0.name == was.name } }
            let after = groups.groups[was.group].after, holders = after.filter { here($0) != nil }
            // The piece that showed it, or the one that has its page second now, has it no more: taken out of the page, though another piece
            // of the shot still declares it out of sight (Codex CXSHOTS8 R3).
            let dropped = after.contains { ($0.id == was.shot.id || $0.holds(was.second)) && $0.moments != nil && here($0) == nil }
            // Still in the page and shown by no piece: trimmed out, at where it would be (in its own clip, else in the first piece). Shown
            // by a piece that was matched with another copy of it, or in no piece's page any more: gone.
            if !dropped, let holder = holders.first(where: { $0.id == was.shot.id }) ?? (holders.contains { here($0)!.shown } ? nil : holders.first) {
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
               abs(same.sourceStart - shot.sourceStart) <= epsilon, abs(same.speed - shot.speed) < 1e-9, let run = alone[shot.id] {
                let redrawn = timeline(composite.redrawn, length: composite.length, in: run)
                section.partRenders.append(PartRender(shot: shot.id, track: shot.track, redrawn: redrawn,
                                                      kept: complement(redrawn, within: SourceSpan(start: run.start, end: run.end))))
            }
        }
    }

    /// Why a page's movie is another one, as far as both records say: another method, another environment, else something else in its key.
    static func why(_ old: SnapshotShot, _ new: SnapshotShot) -> DrawnShot.Why {
        if let was = old.method?.used, let now = new.method?.used, was != now { return .anotherMethod }
        return !old.environment.isEmpty && !new.environment.isEmpty && old.environment != new.environment ? .anotherSystem : .other
    }

    /// The clips whose run changed by its frames alone, with that run now: one piece, the same before and after, its settings, edges and
    /// level as they were, not changed by a neighbour's transition. Anything else changed on it, and the whole shot changed (contract 5).
    static func redrawnAlone(_ diff: EditDiff) -> [String: EditRun] {
        var alone: [String: EditRun] = [:]
        for track in diff.tracks where track.kind == .picture {
            for change in track.changed where !change.byNeighbour {
                let before = track.before[change.before], after = track.after[change.after]
                if after.pieces.count == 1, before.pieces == after.pieces, before.settings == after.settings, before.head == after.head,
                   before.tail == after.tail, before.level == after.level { alone[after.pieces[0]] = after }
            }
        }
        return alone
    }

    /// Page-second spans where the run shows them on the timeline, in order: in all it renders, a transition's share past the clip's own edges
    /// too, and where that share holds the movie's first or last frame (it has `length` page seconds), with that frame.
    static func timeline(_ spans: [SourceSpan], length: Double?, in run: EditRun) -> [SourceSpan] {
        spans.compactMap { span -> SourceSpan? in
            let from = span.start <= 0 ? run.sourceStart : max(span.start, run.sourceStart)
            let to = span.end >= (length ?? .infinity) - 1e-6 ? run.sourceEnd : min(span.end, run.sourceEnd)
            guard to > from else { return nil }
            return SourceSpan(start: run.timelineTime(atSource: from), end: run.timelineTime(atSource: to))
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
    private static func offMoments(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, with context: EditMomentContext,
                                   half: Double, epsilon: Double) {
        guard !after.ties.isEmpty else { return }
        let now = times(after), was = times(before)
        let moved = Set((context.groups.pairs + context.groups.hits).filter { $0.moved(half) }.map { "\($0.after.shot.id)#\($0.after.name)" })
        let elsewhere = Set(section.drawnAgain.filter { $0.why == .anotherSystem }.map(\.shot))
        for tie in after.ties {
            guard let off = off(tie, times: now), abs(off) > half, let at = tie.anchorAt else { continue }
            if let old = context.ties.earlier[tie.item], context.groups.sameMoment(old, tie), abs(old.offset - tie.offset) <= epsilon,
               let offBefore = Self.off(old, times: was), abs(offBefore) > half, abs(offBefore - off) <= half { continue }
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
