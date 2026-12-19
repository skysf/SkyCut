import Foundation
import SrtFlowCore

// MARK: - What follows a code shot's moment, in the timeline: ties kept up with every change, and linkage rule 14
//
// What it covers (docs/plans/2026-12-18-code-shots.md, sections 6.1–6.6): where every code shot's moments fall on the timeline, V1's
// shots too (`momentTimes`, through each piece's own mapping, also a moment it doesn't show); the tied items (clips off V1 in no link
// group, texts, shapes, filters, standalone original lines) and where their anchors sit; the bookkeeping every change runs, whatever the
// Linkage switch (`keepUp`: a tie whose shot was split names the piece that shows its moment; an original line of a split narration
// names the piece its words are in; a tie goes when the change moved its item off its moment, its anchor left the item, its media was
// swapped, its shot or moment is gone, or its item can't be tied any more: on V1, in a link group, a code shot, a preset member, a line
// made from a sound); which items are their moment's (`owned`: V1's rules skip them); and rule 14, called only from
// `TimelineLinkage.follow` / `followMoments` (`move`): each untouched tied item moves by its moment's shift, keeping its offset (a piece
// a split made shows its moments where its origin did); never before 0:00, never a voice over another heard voice on any track, V1's
// included (MomentTies, SrtFlowCore).
// What it doesn't: making a tie (the AI's `follow` / `ties`), V1's rules (TimelineLinkage), landing collisions (TimelineLinkageLanding).
// Cost: returns at once when nothing is tied and nothing was cut (the lines' re-pointing reads clips only for a split); linear in the
// timeline's items otherwise.

enum TimelineMomentFollow {
    static let epsilon = TimelineLinkage.epsilon

    // MARK: Moments on the timeline

    /// Every known moment of every code shot on any track (and its hit, a moment named `hit` when above 0) at its timeline time.
    static func momentTimes(in state: TimelineState) -> [MomentTies.Key: Double] {
        var times: [MomentTies.Key: Double] = [:]
        for clip in state.mainClips + state.laneClips {
            guard let record = clip.webMotion, let moments = record.provenance?.moments else { continue }
            let piece = TimelineLinkage.Piece(clip)
            for moment in moments { times[.init(shot: clip.id, moment: moment.name)] = piece.time(atSource: moment.time) }
            if record.hitTime > 0 { times[.init(shot: clip.id, moment: "hit")] = piece.time(atSource: record.hitTime) }
        }
        return times
    }

    /// The page second a shot's moment is at (nil: unknown, or no such moment).
    static func second(of moment: String, in clip: EditClip) -> Double? {
        guard let record = clip.webMotion else { return nil }
        if moment == "hit", record.hitTime > 0 { return record.hitTime }
        return record.provenance?.moments?.first { $0.name == moment }?.time
    }

    // MARK: Tied items

    enum Kind { case clip, text, shape, filter, cue }

    struct Tied {
        var id: UUID
        var kind: Kind
        var tie: MomentTie
        var start: Double
        var end: Double
        /// Where the anchor sits now; nil when it isn't inside the item any more.
        var anchorTime: Double?
    }

    static func hasTies(_ state: TimelineState) -> Bool {
        state.mainClips.contains { $0.momentTie != nil } || state.overlayTracks.contains { $0.clips.contains { $0.momentTie != nil } }
            || state.audioTracks.contains { $0.clips.contains { $0.momentTie != nil } } || state.textOverlays.contains { $0.momentTie != nil }
            || state.shapes.contains { $0.momentTie != nil } || state.filters.contains { $0.momentTie != nil }
            || state.subtitleCompanion?.cueMeta.values.contains { $0.tie != nil } == true
    }

    static func tied(in state: TimelineState) -> [Tied] {
        var items: [Tied] = []
        for clip in state.laneClips {
            guard let tie = clip.momentTie else { continue }
            let inside = tie.anchor >= clip.sourceStart - epsilon && tie.anchor <= clip.sourceStart + clip.sourceDuration + epsilon
            items.append(Tied(id: clip.id, kind: .clip, tie: tie, start: clip.timelineStart, end: clip.timelineEnd,
                              anchorTime: inside ? MomentTies.anchorTime(clipStart: clip.timelineStart, sourceStart: clip.sourceStart,
                                                                         speed: clip.speed, anchor: tie.anchor) : nil))
        }
        func span(_ id: UUID, _ kind: Kind, _ tie: MomentTie?, _ start: Double, _ duration: Double) {
            guard let tie else { return }
            let inside = tie.anchor >= -epsilon && tie.anchor <= duration + epsilon
            items.append(Tied(id: id, kind: kind, tie: tie, start: start, end: start + duration, anchorTime: inside ? start + tie.anchor : nil))
        }
        for text in state.textOverlays { span(text.id, .text, text.momentTie, text.timelineStart, text.duration) }
        for shape in state.shapes { span(shape.id, .shape, shape.momentTie, shape.timelineStart, shape.duration) }
        for filter in state.filters { span(filter.id, .filter, filter.momentTie, filter.timelineStart, filter.duration) }
        let meta = state.subtitleCompanion?.cueMeta ?? [:]
        for cue in state.subtitleCues(of: .original) { span(cue.id, .cue, meta[cue.id]?.tie, cue.start, cue.end - cue.start) }
        return items
    }

    /// The items that are their moment's (V1's rules leave them alone): every tied item, and the translations of a tied original.
    static func owned(in state: TimelineState) -> Set<UUID> {
        guard hasTies(state) else { return [] }
        return Set(tied(in: state).map(\.id)).union(translations(in: state).full.keys)
    }

    /// The translations that go with tied lines (Codex CXSHOTS4 C8, CXSHOTS6 R5): every line each was made from is tied, whatever moments they
    /// follow, so it is their moments' (V1's rules skip it) and moves when those move by one shift. `originals`: the original lines there are,
    /// so a deleted one doesn't count (nil: every line it names does). Translation → its lines. The edit receipt asks it too.
    static func translations(_ links: [UUID: TranslationLink], of lines: [UUID: MomentTie], among originals: Set<UUID>? = nil) -> [UUID: [UUID]] {
        links.compactMapValues { link in
            let sources = originals.map { there in link.sourceIDs.filter(there.contains) } ?? link.sourceIDs
            return sources.isEmpty || sources.contains { lines[$0] == nil } ? nil : sources
        }
    }

    /// `full`: the ones above, as the timeline has them; `partly`: only some of their lines are tied, so V1's rules may move one but never
    /// delete it while a tied line it was made from stays (R5).
    static func translations(in state: TimelineState) -> (full: [UUID: [UUID]], partly: Set<UUID>) {
        guard let companion = state.subtitleCompanion, !companion.translationLinks.isEmpty, hasTies(state) else { return ([:], []) }
        let originals = Set(state.subtitleCues(of: .original).map(\.id))
        let lines = companion.cueMeta.compactMapValues(\.tie).filter { originals.contains($0.key) }
        let full = translations(companion.translationLinks, of: lines, among: originals)
        let partly = companion.translationLinks.filter { id, link in full[id] == nil && link.sourceIDs.contains { lines[$0] != nil } }
        return (full, Set(partly.keys))
    }

    // MARK: Bookkeeping (plan 6.4 step 2), whatever the Linkage switch

    /// Keeps ties and lines' sources up with the change from `before` to `next`, before any linkage rule moves anything.
    static func keepUp(_ next: inout TimelineState, after before: TimelineState) {
        let lineage = TimelineLineage(before: before, after: next)
        repointLines(&next, before: before, lineage: lineage)
        guard hasTies(next) else { return }
        repointTies(&next, lineage: lineage)
        let was = Dictionary(tied(in: before).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let clipsBefore = Dictionary(before.allClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let clipsNow = Dictionary(next.allClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let moments = momentTimes(in: next)
        var dropped = ineligible(in: next)
        for item in tied(in: next) where !dropped.contains(item.id) {
            let shot = clipsNow[item.tie.shot]
            // Gone: the shot, a moment its movie doesn't have, or the shot itself as a code shot (an ordinary file replaced it, keeping its
            // id: Codex CXSHOTS4 C9).
            let gone = shot.map { $0.webMotion == nil || ($0.webMotion?.provenance?.moments != nil && second(of: item.tie.moment, in: $0) == nil) } ?? true
            if gone || item.anchorTime == nil { dropped.insert(item.id); continue }
            if item.kind == .clip, let old = clipsBefore[item.id], let now = clipsNow[item.id],
               old.sourceURL != now.sourceURL || old.stillImageURL != now.stillImageURL {
                dropped.insert(item.id)
                continue
            }
            // A tie the change kept on the item: it goes only when the change moved the item off its moment (a deliberate remap).
            guard let earlier = was[item.id], earlier.tie == item.tie, let anchorBefore = earlier.anchorTime else { continue }
            if !MomentTies.keeps(anchorBefore: anchorBefore, anchorAfter: item.anchorTime, momentAfter: moments[key(item.tie)],
                                 offset: item.tie.offset, epsilon: epsilon) { dropped.insert(item.id) }
        }
        if !dropped.isEmpty { untie(dropped, in: &next) }
    }

    static func key(_ tie: MomentTie) -> MomentTies.Key { .init(shot: tie.shot, moment: tie.moment) }

    /// Ties on items that can't follow a moment (plan 6.1) go, whatever their age: a clip on V1 or in a link group (rule 13 keeps a
    /// picture with its sound), a code shot, a preset group's member, a line made from a sound (it follows its sound).
    private static func ineligible(in state: TimelineState) -> Set<UUID> {
        var ids = Set(state.mainClips.filter { $0.momentTie != nil }.map(\.id))
        for clip in state.laneClips where clip.momentTie != nil && (clip.linkGroup != nil || clip.webMotion != nil) { ids.insert(clip.id) }
        for text in state.textOverlays where text.momentTie != nil && text.motionPreset != nil { ids.insert(text.id) }
        for shape in state.shapes where shape.momentTie != nil && shape.motionPreset != nil { ids.insert(shape.id) }
        for (id, meta) in state.subtitleCompanion?.cueMeta ?? [:] where meta.tie != nil && meta.provenance != nil { ids.insert(id) }
        return ids
    }

    /// A tie whose shot was split names the piece cut from it that shows its moment now (the right piece of a split at the moment).
    private static func repointTies(_ next: inout TimelineState, lineage: TimelineLineage) {
        let shots = Dictionary((next.mainClips + next.laneClips).filter { $0.webMotion != nil }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        func repointed(_ tie: MomentTie) -> MomentTie? {
            guard let shot = shots[tie.shot], let second = second(of: tie.moment, in: shot),
                  !shows(second, TimelineLinkage.Piece(shot)) else { return nil }
            guard let piece = lineage.cut(from: tie.shot).first(where: { shows(second, $0) }) else { return nil }
            var moved = tie
            moved.shot = piece.id
            return moved
        }
        for clip in next.laneClips { if let tie = clip.momentTie, let moved = repointed(tie) { next.update(clip.id) { $0.momentTie = moved } } }
        for text in next.textOverlays { if let tie = text.momentTie, let moved = repointed(tie) { next.updateTextOverlay(text.id) { $0.momentTie = moved } } }
        for shape in next.shapes { if let tie = shape.momentTie, let moved = repointed(tie) { next.updateShape(shape.id) { $0.momentTie = moved } } }
        for filter in next.filters { if let tie = filter.momentTie, let moved = repointed(tie) { next.updateFilter(filter.id) { $0.momentTie = moved } } }
        for (id, meta) in next.subtitleCompanion?.cueMeta ?? [:] {
            if let tie = meta.tie, let moved = repointed(tie) { next.subtitleCompanion?.cueMeta[id]?.tie = moved }
        }
    }

    /// Half-open, as splits give a moment to the right piece: `sourceStart ≤ second < sourceEnd`, both ends moved down by epsilon.
    private static func shows(_ second: Double, _ piece: TimelineLinkage.Piece) -> Bool {
        second >= piece.sourceStart - epsilon && second < piece.sourceEnd - epsilon
    }

    /// An original line made from a narration (or any clip) that this change split names the piece its words are in now, so it keeps its
    /// owner through later edits (rule 11; until 2026-12-19 the right piece's lines kept naming the left one).
    private static func repointLines(_ next: inout TimelineState, before: TimelineState, lineage: TimelineLineage) {
        // Most changes cut nothing (every drag step): then no line changes owner, and no clip is read.
        guard !lineage.pieces.isEmpty, let meta = next.subtitleCompanion?.cueMeta, !meta.isEmpty else { return }
        let cues = Dictionary(before.subtitleCues(of: .original).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, entry) in meta {
            guard let source = entry.provenance?.clipID else { continue }
            let pieces = lineage.cut(from: source)
            guard !pieces.isEmpty, let was = before.clip(with: source), let cue = cues[id] else { continue }
            let second = entry.provenance?.sourceStart ?? TimelineLinkage.Piece(was).source(at: cue.start)
            if let still = next.clip(with: source), shows(second, TimelineLinkage.Piece(still)) { continue }
            guard let piece = pieces.first(where: { shows(second, $0) }) else { continue }
            next.subtitleCompanion?.cueMeta[id]?.provenance?.clipID = piece.id
        }
    }

    private static func untie(_ ids: Set<UUID>, in state: inout TimelineState) {
        for id in ids {
            state.update(id) { $0.momentTie = nil }
            state.updateTextOverlay(id) { $0.momentTie = nil }
            state.updateShape(id) { $0.momentTie = nil }
            state.updateFilter(id) { $0.momentTie = nil }
            if state.subtitleCompanion?.cueMeta[id]?.tie != nil { state.subtitleCompanion?.cueMeta[id]?.tie = nil }
        }
    }

    // MARK: Rule 14, called only from TimelineLinkage

    /// What rule 14 did: who followed, who stayed and why, and what moved (for the one landing pass with V1's moves).
    struct Outcome {
        var followed: Set<UUID> = []
        var notFollowed: [UUID: String] = [:]
        var lanes: Set<UUID> = []
        var texts: Set<UUID> = []
        var filters: Set<UUID> = []
    }

    /// Each tied item this change didn't touch moves by its moment's shift (`MomentTies.plan`); landing collisions is the caller's.
    static func move(from before: TimelineState, to after: inout TimelineState) -> Outcome {
        guard hasTies(after) else { return Outcome() }
        var momentsBefore = momentTimes(in: before)
        let momentsAfter = momentTimes(in: after)
        origins(&momentsBefore, after: momentsAfter, in: after)
        guard momentsBefore != momentsAfter else { return Outcome() }
        let (was, now) = (Previous(before), Previous(after))
        let items = tied(in: after).filter { was.untouched($0, now: now) }
        let ids = Set(items.map(\.id)), voices = heardVoices(in: after)
        let cues = Dictionary(after.allSubtitleCues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lines = Dictionary(tied(in: after).filter { $0.kind == .cue }.map { ($0.id, $0.tie) }, uniquingKeysWith: { first, _ in first })
        // A translation goes with its lines when their moments move by one shift (the moments may differ; CXSHOTS6 R5); lines on
        // moments that moved differently move on their own, and it stays where it is.
        func shift(_ line: UUID) -> Double? {
            lines[line].flatMap { tie in momentsAfter[key(tie)].flatMap { now in momentsBefore[key(tie)].map { now - $0 } } }
        }
        let groups = translations(in: after).full.filter { _, sources in
            guard let first = sources.first.flatMap(shift) else { return false }
            return sources.allSatisfy { shift($0).map { abs($0 - first) <= epsilon } ?? false }
        }
        // A line's span takes in its translations: none of them may cross 0:00 either (nothing is trimmed there; C8).
        var heads: [UUID: Double] = [:]
        for (translation, sources) in groups { for source in sources { heads[source] = min(heads[source] ?? .infinity, cues[translation]?.start ?? .infinity) } }
        var plan = MomentTies.plan(
            items.map { MomentTies.Item(id: $0.id, key: key($0.tie), start: min($0.start, heads[$0.id] ?? .infinity), end: $0.end,
                                        voice: voices[$0.id] != nil) },
            before: momentsBefore, after: momentsAfter,
            voices: voices.filter { !ids.contains($0.key) }.map { (start: $0.value.start, end: $0.value.end) }, epsilon: epsilon)
        together(&plan, groups)
        var outcome = Outcome()
        outcome.notFollowed = plan.stays.mapValues(\.rawValue)
        var timings: [UUID: SubtitleTrackEditing.Timing] = [:]
        for item in items {
            guard let delta = plan.moves[item.id] else { continue }
            outcome.followed.insert(item.id)
            switch item.kind {
            case .clip: outcome.lanes.insert(item.id)
            case .text: outcome.texts.insert(item.id)
            case .filter: outcome.filters.insert(item.id)
            case .shape: break
            case .cue:
                // The line whole (rule 12's two-end retiming is V1's); its translations below.
                if let cue = cues[item.id] { timings[item.id] = .init(start: cue.start + delta, end: cue.end + delta, words: cue.words) }
            }
        }
        // A translation moves whole with its lines, by their one shift, when they all move.
        for (translation, sources) in groups {
            guard let delta = sources.first.flatMap({ plan.moves[$0] }), sources.allSatisfy({ plan.moves[$0].map { abs($0 - delta) <= epsilon } ?? false }),
                  let cue = cues[translation] else { continue }
            timings[translation] = .init(start: cue.start + delta, end: cue.end + delta, words: cue.words)
        }
        let moves = plan.moves
        for index in after.overlayTracks.indices { for at in after.overlayTracks[index].clips.indices {
            if let delta = moves[after.overlayTracks[index].clips[at].id] { after.overlayTracks[index].clips[at].timelineStart += delta } } }
        for index in after.audioTracks.indices { for at in after.audioTracks[index].clips.indices {
            if let delta = moves[after.audioTracks[index].clips[at].id] { after.audioTracks[index].clips[at].timelineStart += delta } } }
        for index in after.textOverlays.indices { if let delta = moves[after.textOverlays[index].id] { after.textOverlays[index].timelineStart += delta } }
        for index in after.shapes.indices { if let delta = moves[after.shapes[index].id] { after.shapes[index].timelineStart += delta } }
        for index in after.filters.indices { if let delta = moves[after.filters[index].id] { after.filters[index].timelineStart += delta } }
        if !timings.isEmpty {
            after.editSubtitleTracks { original, companion in SubtitleTrackEditing.setTimings(timings, original: &original, companion: &companion) }
        }
        return outcome
    }

    /// Lines that share a translation move together or stay together: one that stays keeps its fellows where they are, with its reason.
    private static func together(_ plan: inout MomentTies.Plan, _ groups: [UUID: [UUID]]) {
        var settled = false
        while !settled {
            settled = true
            for sources in groups.values {
                let stays = plan.stays
                guard let why = sources.compactMap({ stays[$0] }).first else { continue }
                for source in sources where plan.moves[source] != nil {
                    plan.moves[source] = nil
                    plan.stays[source] = why
                    settled = false
                }
            }
        }
    }

    /// A piece this change cut from a shot (a split, `cutFrom`) had its moments where its origin had them before the change: its tied
    /// items move by the real shift (none for a plain split), never "unknown".
    private static func origins(_ before: inout [MomentTies.Key: Double], after: [MomentTies.Key: Double], in state: TimelineState) {
        let missing = after.keys.filter { before[$0] == nil }
        guard !missing.isEmpty else { return }
        let shots = Dictionary((state.mainClips + state.laneClips).filter { $0.webMotion != nil }.map { ($0.id, $0.cutFrom) },
                               uniquingKeysWith: { first, _ in first })
        for key in missing {
            var origin = shots[key.shot] ?? nil, steps = 0
            while let id = origin, before[.init(shot: id, moment: key.moment)] == nil, steps < shots.count {
                origin = shots[id] ?? nil
                steps += 1
            }
            if let id = origin, let time = before[.init(shot: id, moment: key.moment)] { before[key] = time }
        }
    }

    /// The items before the change, by id: "not touched by this change" (rule 5) is the same value before and after, its tie aside.
    private struct Previous {
        let clips: [UUID: EditClip]
        let texts: [UUID: TextOverlay]
        let shapes: [UUID: ShapeAnnotation]
        let filters: [UUID: FilterClip]
        let cues: [UUID: SubtitleCue]

        init(_ state: TimelineState) {
            clips = Dictionary(state.laneClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            texts = Dictionary(state.textOverlays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            shapes = Dictionary(state.shapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            filters = Dictionary(state.filters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            cues = Dictionary(state.subtitleCues(of: .original).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }

        func untouched(_ item: Tied, now: Previous) -> Bool {
            switch item.kind {
            case .clip:
                guard var old = clips[item.id], var current = now.clips[item.id] else { return false }
                (old.momentTie, current.momentTie) = (nil, nil)
                return old == current
            case .text:
                guard var old = texts[item.id] else { return false }
                old.momentTie = item.tie
                return now.texts[item.id] == old
            case .shape:
                guard var old = shapes[item.id] else { return false }
                old.momentTie = item.tie
                return now.shapes[item.id] == old
            case .filter:
                guard var old = filters[item.id] else { return false }
                old.momentTie = item.tie
                return now.filters[item.id] == old
            case .cue:
                guard let old = cues[item.id] else { return false }
                return old.start == item.start && old.end == item.end
            }
        }
    }

    /// How SkyCut infers a voice for a clip without a saved role, as the delivery checks do (its own voice-over folders:
    /// AIListenVoicePlan.Provenance); installed by the open projects' registry (AIListenVoiceCheck.installMomentVoices). The checks that
    /// run linkage alone install their own.
    nonisolated(unsafe) static var inferredVoice: ((EditClip) -> Bool)?

    /// Every heard voice clip and its span, V1's included: a saved role says (voice or not); without one, the source of original lines
    /// (narration, an interview, a presenter on V1) or an inferred voice (narration SkyCut made, with or without lines; Codex CXSHOTS4
    /// C7); not muted, silent, hidden or on a hidden lane.
    static func heardVoices(in state: TimelineState) -> [UUID: (start: Double, end: Double)] {
        let speakers = Set((state.subtitleCompanion?.cueMeta.values.compactMap { $0.provenance?.clipID }) ?? [])
        let inferred = inferredVoice
        var voices: [UUID: (start: Double, end: Double)] = [:]
        for clip in state.mainClips + state.laneClips
            where (clip.soundRole.map { $0 == .voice } ?? (speakers.contains(clip.id) || inferred?(clip) == true)) && clip.hasAudio
            && !clip.isMuted && clip.volume > 0 && !clip.isHidden && !(state.location(of: clip.id).map { state.isLaneHidden($0.track) } ?? true) {
            voices[clip.id] = (clip.timelineStart, clip.timelineEnd)
        }
        return voices
    }

    /// The same timeline with each item's tie as it is in `next`: linkage's "touched by this change" (rule 5) compares whole values, and
    /// a tie the bookkeeping dropped or re-pointed is not a touch.
    static func aligningTies(_ before: TimelineState, with next: TimelineState) -> TimelineState {
        guard hasTies(before) || hasTies(next) else { return before }
        var basis = before
        let clips = Dictionary((next.mainClips + next.laneClips).map { ($0.id, $0.momentTie) }, uniquingKeysWith: { first, _ in first })
        for clip in basis.mainClips + basis.laneClips {
            if let tie = clips[clip.id], tie != clip.momentTie { basis.update(clip.id) { $0.momentTie = tie } }
        }
        let texts = Dictionary(next.textOverlays.map { ($0.id, $0.momentTie) }, uniquingKeysWith: { first, _ in first })
        for index in basis.textOverlays.indices { if let tie = texts[basis.textOverlays[index].id] { basis.textOverlays[index].momentTie = tie } }
        let shapes = Dictionary(next.shapes.map { ($0.id, $0.momentTie) }, uniquingKeysWith: { first, _ in first })
        for index in basis.shapes.indices { if let tie = shapes[basis.shapes[index].id] { basis.shapes[index].momentTie = tie } }
        let filters = Dictionary(next.filters.map { ($0.id, $0.momentTie) }, uniquingKeysWith: { first, _ in first })
        for index in basis.filters.indices { if let tie = filters[basis.filters[index].id] { basis.filters[index].momentTie = tie } }
        return basis
    }
}
