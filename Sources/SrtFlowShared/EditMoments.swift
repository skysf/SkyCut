import Foundation

// MARK: - What a round did to code shots' moments and to what follows them (code-shots plan section 9)
//
// What it covers: from two snapshots, the receipt's moments section (ReceiptMoments). A shot's pieces are followed across the round
// by their clip, or for a piece a split cut from one, by its page, track, speed and where the page's 0 s sits; a moment is compared
// where some piece of its shot shows it: moved by more than half a frame, appeared, gone (no longer in its page), or no longer shown
// (trimmed out). A shot whose page didn't change under another movie key was drawn again (another method, another rendering
// environment, something else in its key): a change, never "unchanged" (EditReceipt). A new movie drawn with a simpler method than its
// page asks for needs a look. A part render whose recipe kept the frames of the movie the clip had before the round, the piece not
// moved, changed only the frames it drew. Tied items on their moment before and after that moved are explained (`followed`, kept by
// EditDiff for the moves' and items' explanations); tied items more than half a frame off their moment plus offset are reported with
// why when it can be told (it would start before 0:00; it would put its voice over another heard voice; its shot was drawn again in
// another rendering environment with this moment moved; the Linkage switch is off), unless they were off it by as much before; items
// and V1 cuts that sat on a moment shown before and after and are off it now, and tied items gone with their tie (a merged line),
// are reported only. "On a moment": within half a frame of the project's grid.
// What it doesn't: the values (the App's adapter: EditSnapshotAdapter), spots and counts (EditReceiptSummary, EditReceiptCounts).
// Cost: nothing without code shots or ties; otherwise linear in the shots, ties and items, and a binary search per moment.

public enum EditMoments {
    /// Half a frame of the project's grid.
    public static func halfFrame(_ snapshot: EditSnapshot) -> Double { 0.5 / max(1, snapshot.output.frameRate) }

    /// Each shot's moments by name, at their times through its own piece (shown or not).
    static func times(_ snapshot: EditSnapshot) -> [String: [String: Double]] {
        var result: [String: [String: Double]] = [:]
        for shot in snapshot.shots {
            guard let moments = shot.moments else { continue }
            var names: [String: Double] = [:]
            for moment in moments where names[moment.name] == nil { names[moment.name] = moment.at }
            result[shot.id] = names
        }
        return result
    }

    /// How far a tie's anchor sits from its moment plus its offset (nil: its anchor or its moment isn't known).
    static func off(_ tie: SnapshotTie, times: [String: [String: Double]]) -> Double? {
        guard let anchor = tie.anchorAt, let moment = times[tie.shot]?[tie.moment] else { return nil }
        return anchor - (moment + tie.offset)
    }

    /// Tied items that moved with their moment: tied to the same shot's moment (or a piece a split cut from it) by the same offset
    /// before and after, on it both times, and moved by exactly as much as the moment did; with whatever moves with them (a line's
    /// translations, a narration's lines), at the same shift. An item re-tied to another shot's moment of that name, or nudged while
    /// its moment stayed, is no follower.
    public static func followed(before: EditSnapshot, after: EditSnapshot, epsilon: Double) -> [FollowedItem] {
        guard !before.ties.isEmpty, !after.ties.isEmpty else { return [] }
        let half = halfFrame(after), was = times(before), now = times(after)
        let origin = Families(before: before.shots, after: after.shots, epsilon: epsilon).origin
        let earlier = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [FollowedItem] = []
        for tie in after.ties {
            guard let old = earlier[tie.item], old.moment == tie.moment, origin[tie.shot] == old.shot, abs(old.offset - tie.offset) <= epsilon,
                  let offBefore = off(old, times: was), let offAfter = off(tie, times: now), abs(offBefore) <= half, abs(offAfter) <= half,
                  let from = old.anchorAt, let to = tie.anchorAt, abs(to - from) > epsilon,
                  let momentFrom = was[old.shot]?[old.moment], let momentTo = now[tie.shot]?[tie.moment],
                  abs((momentTo - momentFrom) - (to - from)) <= epsilon else { continue }
            result.append(FollowedItem(item: tie.item, kind: tie.kind, moment: tie.moment, shift: to - from))
            for follower in tie.followers {
                result.append(FollowedItem(item: follower.id, kind: follower.kind, moment: tie.moment, shift: to - from))
            }
        }
        return result.sorted { $0.item < $1.item }
    }

    /// The section for a round, nil when neither side has a code shot or a tie, or nothing in it is there.
    public static func section(_ diff: EditDiff) -> ReceiptMoments? {
        let before = diff.before, after = diff.after
        guard !(before.shots.isEmpty && after.shots.isEmpty && before.ties.isEmpty && after.ties.isEmpty) else { return nil }
        let epsilon = diff.tolerances.epsilon, half = halfFrame(after)
        var section = ReceiptMoments()
        let families = Families(before: before.shots, after: after.shots, epsilon: epsilon)
        compareMoments(&section, families: families, half: half)
        compareDrawings(&section, before: before, after: after, families: families, epsilon: epsilon)
        section.partRenders = section.partRenders.filter { onlyRedrawn($0.shot, in: diff) }
        section.followed = diff.followed
        offMoments(&section, before: before, after: after, half: half, epsilon: epsilon)
        EditNearMoments.find(&section, before: before, after: after, families: families, half: half)
        return section.isEmpty ? nil : section
    }

    /// The after side's pieces by the before piece each comes from: the same clip, else the one a split cut it from (same track, page
    /// and speed, the page's 0 s at the same timeline second, inside its page seconds). Pieces from nowhere are new shots.
    struct Families {
        var pieces: [String: [SnapshotShot]] = [:]
        var origin: [String: String] = [:]
        var newcomers: [SnapshotShot] = []
        let before: [SnapshotShot]
        let beforeByID: [String: SnapshotShot]

        init(before: [SnapshotShot], after: [SnapshotShot], epsilon: Double) {
            self.before = before
            beforeByID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let byPage = Dictionary(grouping: before) { "\($0.track)\u{1}\($0.page)" }
            for shot in after {
                let from = beforeByID[shot.id] ?? byPage["\(shot.track)\u{1}\(shot.page)"]?.first { old in
                    abs(old.speed - shot.speed) < 1e-9 && abs(old.anchor - shot.anchor) <= epsilon
                        && shot.sourceStart >= old.sourceStart - epsilon && shot.sourceEnd <= old.sourceEnd + epsilon
                }
                if let from {
                    pieces[from.id, default: []].append(shot)
                    origin[shot.id] = from.id
                } else {
                    newcomers.append(shot)
                }
            }
        }

        /// The moments some piece of `old`'s family shows after the round: the piece that shows it, its time and the piece's anchor
        /// (the timeline second of its page's 0 s).
        func shownAfter(_ old: SnapshotShot) -> [String: (shot: String, at: Double, anchor: Double)] {
            var shown: [String: (shot: String, at: Double, anchor: Double)] = [:]
            for piece in pieces[old.id] ?? [] {
                for moment in piece.moments ?? [] where moment.shown && shown[moment.name] == nil {
                    shown[moment.name] = (piece.id, moment.at, piece.anchor)
                }
            }
            return shown
        }
    }

    private static func compareMoments(_ section: inout ReceiptMoments, families: Families, half: Double) {
        for old in families.before {
            let pieces = families.pieces[old.id] ?? []
            let shownBefore = (old.moments ?? []).filter(\.shown)
            let shownAfter = families.shownAfter(old)
            let known = pieces.contains { $0.moments != nil }
            for moment in shownBefore {
                if let now = shownAfter[moment.name] {
                    // Moved within its piece (a render that drew it elsewhere, another speed): a shot carried whole, by a ripple or by
                    // V1, moves no moment of its own (what sat on it and stayed is near_moment's).
                    if abs((now.at - now.anchor) - (moment.at - old.anchor)) > half {
                        section.moved.append(MovedMoment(shot: now.shot, moment: moment.name, from: moment.at, to: now.at))
                    }
                } else if pieces.isEmpty {
                    section.gone.append(PlacedMoment(shot: old.id, moment: moment.name, at: moment.at))
                } else if known {
                    // In its page still, trimmed out of every piece: where it would be in the piece that kept the clip (or the first).
                    let holder = pieces.first { $0.id == old.id } ?? pieces[0]
                    if let would = pieces.lazy.compactMap({ $0.moments?.first { $0.name == moment.name } }).first {
                        section.notShown.append(PlacedMoment(shot: holder.id, moment: moment.name,
                                                             at: holder.moments?.first { $0.name == moment.name }?.at ?? would.at))
                    } else {
                        section.gone.append(PlacedMoment(shot: old.id, moment: moment.name, at: moment.at))
                    }
                }
            }
            let wasShown = Set(shownBefore.map(\.name))
            for (name, now) in shownAfter where !wasShown.contains(name) {
                section.appeared.append(PlacedMoment(shot: now.shot, moment: name, at: now.at))
            }
        }
        for shot in families.newcomers {
            for moment in shot.moments ?? [] where moment.shown {
                section.appeared.append(PlacedMoment(shot: shot.id, moment: moment.name, at: moment.at))
            }
        }
        section.moved.sort { ($0.to, $0.shot, $0.moment) < ($1.to, $1.shot, $1.moment) }
        for list in [\ReceiptMoments.appeared, \.gone, \.notShown] {
            section[keyPath: list].sort { ($0.at, $0.shot, $0.moment) < ($1.at, $1.shot, $1.moment) }
        }
    }

    /// Shots drawn again, simpler drawings and part renders.
    private static func compareDrawings(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, families: Families,
                                        epsilon: Double) {
        for shot in after.shots {
            let span = SourceSpan(start: shot.start, end: shot.end)
            let same = families.beforeByID[shot.id]
            let origin = families.origin[shot.id].flatMap { families.beforeByID[$0] }
            if let old = same, old.page == shot.page, let was = old.movie, let now = shot.movie, was != now {
                let why: DrawnShot.Why = old.method?.used != shot.method?.used ? .anotherMethod
                    : old.environment != shot.environment ? .anotherSystem : .other
                section.drawnAgain.append(DrawnShot(shot: shot.id, track: shot.track, at: span, why: why))
            }
            // A simpler drawing is news when its movie is: drawn this round (a render, a re-render, a recovery), or a new shot.
            if let method = shot.method, method.steppedDown, origin?.movie != shot.movie || origin == nil {
                section.steppedDown.append(DrawnShot(shot: shot.id, track: shot.track, at: span, used: method.used,
                                                     wanted: method.wanted, reason: method.why))
            }
            if let old = same, old.page != shot.page, let composite = shot.composite, let digest = old.movieDigest, composite.base == digest,
               abs(old.start - shot.start) <= epsilon, abs(old.end - shot.end) <= epsilon,
               abs(old.sourceStart - shot.sourceStart) <= epsilon, abs(old.speed - shot.speed) < 1e-9 {
                let redrawn = timeline(composite.redrawn, in: shot)
                section.partRenders.append(PartRender(shot: shot.id, track: shot.track, redrawn: redrawn,
                                                      kept: complement(redrawn, within: span)))
            }
        }
    }

    /// Whether the shot's run changed by its frames alone: one piece, the same before and after, its settings, edges and level as
    /// they were, not changed by a neighbour's transition. Anything else changed on it, and the whole shot changed (contract 5).
    static func onlyRedrawn(_ shot: String, in diff: EditDiff) -> Bool {
        for track in diff.tracks where track.kind == .picture {
            for change in track.changed where track.after[change.after].pieces == [shot] {
                let before = track.before[change.before], after = track.after[change.after]
                return !change.byNeighbour && before.pieces == [shot] && before.settings == after.settings && before.head == after.head
                    && before.tail == after.tail && before.level == after.level
            }
        }
        return false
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

    /// Tied items off their moment plus offset by more than half a frame, and why when it can be told; never one off it by as much
    /// before the round (nothing new).
    private static func offMoments(_ section: inout ReceiptMoments, before: EditSnapshot, after: EditSnapshot, half: Double,
                                   epsilon: Double) {
        guard !after.ties.isEmpty else { return }
        let now = times(after), was = times(before)
        let earlier = Dictionary(before.ties.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        let origin = Families(before: before.shots, after: after.shots, epsilon: epsilon).origin
        let moved = Set(section.moved.map { "\($0.shot)#\($0.moment)" })
        let elsewhere = Set(section.drawnAgain.filter { $0.why == .anotherSystem }.map(\.shot))
        for tie in after.ties {
            guard let off = off(tie, times: now), abs(off) > half, let at = tie.anchorAt else { continue }
            if let old = earlier[tie.item], old.moment == tie.moment, origin[tie.shot] == old.shot, abs(old.offset - tie.offset) <= epsilon,
               let offBefore = Self.off(old, times: was), abs(offBefore - off) <= half { continue }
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
