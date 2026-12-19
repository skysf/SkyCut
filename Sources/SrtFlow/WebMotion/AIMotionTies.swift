import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - Tying items to a code shot's moments: set_motion ties, and add_clips follow
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 6.1–6.2): which items can be tied (a clip off V1 in no link group, not a code
// shot; a text or shape outside a preset group; a filter; a typed or imported original line: not one made from a sound, not a
// translation), the refusals with one reason code (not_tieable, tied_elsewhere, moment_unknown, moment_not_shown), the tie made where the
// item is (its anchor: its own second at the moment when the moment lies inside it, else its start; the offset: the anchor's time minus
// the moment's), and set_motion's `ties`: a plain edit, one perform in one undo step, `changed` from the state, alone (no render).
// What it doesn't: following (TimelineMomentFollow, linkage rule 14), placing add_clips' items (AITimelineTools, AIClipFollow).

@MainActor
enum AIMotionTies {
    struct Refusal: Error, CustomStringConvertible {
        let reason: String
        let message: String
        /// The call that works instead (Codex CXSHOTS6 R4).
        let next: String
        var description: String { message }
    }

    /// set_motion clip_id=<shot> ties: ["<item id>:<moment>", "<item id>:"].
    static func apply(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let others = args.others(than: ["clip_id", "ties", "project", "confirm_token"])
        guard others.isEmpty else {
            throw AIToolError.refusal("ties goes alone (it ties items, it renders nothing): leave out \(others.joined(separator: ", ")).",
                                      reason: "ties_with_other", next: "Send ties in a call of its own, with only the shot's clip_id.")
        }
        let state = project.state, ids = AIShortIDs(state: state)
        guard let id = (try? args.string("clip_id")).flatMap({ $0 }).flatMap({ try? ids.resolve($0) }), let shot = state.clip(with: id),
              shot.webMotion != nil else {
            throw AIToolError.refusal("ties needs clip_id: the code shot (a web-motion clip) whose moments the items follow.",
                                      reason: "not_a_shot", next: "Read get_timeline and give the code shot's id as clip_id.")
        }
        let malformed = AIToolError.refusal("ties lists 1 to 200 entries, each item_id:moment, or item_id: to untie.", reason: "ties_invalid",
                                            next: "Write each entry as item_id:moment (or item_id: to untie).")
        guard let entries = (try? args.stringArray("ties")).flatMap({ $0 }), (1...200).contains(entries.count) else { throw malformed }
        var changes: [(id: UUID, tie: MomentTie?)] = []
        for entry in entries {
            let parts = entry.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { throw malformed }
            guard let item = try? ids.resolve(parts[0]) else {
                throw AIToolError.refusal("No item has the id \(parts[0]).", reason: "unknown_item", next: "Read get_timeline for the items' ids.")
            }
            changes.append((item, parts[1].isEmpty ? nil : try tie(item, to: parts[1], of: shot, in: state)))
        }
        let before = project.state
        _ = AIUndoGrouping.step(project.effectiveUndoManager) {
            project.perform { state in for change in changes { set(change.tie, on: change.id, in: &state) } }
        }
        let after = project.state, changed = after != before
        let ties: [JSONValue] = changes.map { change in
            var entry: [String: JSONValue] = ["id": .string(ids.short(change.id))]
            entry["moment"] = change.tie.map { .string($0.moment) } ?? .null
            if let tie = change.tie { entry["offset"] = AIFormat.seconds(tie.offset) }
            return .object(entry)
        }
        return .ok(.object(["ties": .array(ties), "changed": .bool(changed),
                            "note": "Tied items follow the moment while Linkage is on; moving one off its moment by hand unties it."]), changed: changed)
    }

    /// Where `moment` of `shot` is on the timeline; refused when the shot has no such moment or this piece doesn't show it.
    static func momentTime(_ moment: String, of shot: EditClip) throws -> Double {
        guard let second = TimelineMomentFollow.second(of: moment, in: shot) else {
            let known = shot.webMotion?.provenance?.moments?.map(\.name) ?? []
            throw Refusal(reason: "moment_unknown", message: "\(shot.name) has no moment named \(moment) (get_timeline lists its moments).",
                          next: known.isEmpty ? "Name the moment in the page (window.motion.moments) and render the shot again, then tie to it."
                            : "Use one of the shot's moments: \(known.joined(separator: ", ")).")
        }
        let piece = TimelineLinkage.Piece(shot)
        guard second >= piece.sourceStart - TimelineLinkage.epsilon, second < piece.sourceEnd - TimelineLinkage.epsilon else {
            throw Refusal(reason: "moment_not_shown", message: "\(shot.name) doesn't show \(moment) (it is trimmed out of this piece).",
                          next: "Use a moment this piece shows (get_timeline gives those their at), or trim the piece to show \(moment) first.")
        }
        return piece.time(atSource: second)
    }

    /// The tie of `item` to `moment` of `shot`, made where the item is now; refused when the item can't be tied (plan 6.1).
    static func tie(_ item: UUID, to moment: String, of shot: EditClip, in state: TimelineState) throws -> MomentTie {
        let at = try momentTime(moment, of: shot)
        guard let span = tieable(item, in: state) else {
            throw Refusal(reason: "not_tieable", message: "That item can't follow a moment: V1 clips, clips in a link group, code shots, preset "
                + "groups and lines made from a sound or translated aren't tied (skycut_guide topic=set_motion section=ties).",
                          next: "Tie a clip on V2 or higher or on an audio track (in no link group), a text, shape or filter, or a typed line.")
        }
        if let existing = span.tie, existing.shot != shot.id {
            throw Refusal(reason: "tied_elsewhere", message: "That item is tied to another shot's moment.",
                          next: "Untie it first: ties [\"item_id:\"], then tie it here.")
        }
        let inside = at >= span.start - TimelineLinkage.epsilon && at < span.end - TimelineLinkage.epsilon
        let anchor = inside ? span.source(at) : span.source(span.start)
        let tie = MomentTie(shot: shot.id, moment: moment, anchor: anchor, offset: (inside ? at : span.start) - at)
        // Never a tie the project wouldn't read back (it would be gone after reopening; Codex CXSHOTS4 C12).
        guard tie.isStorable else {
            throw Refusal(reason: "too_far", message: "That item is more than a day from the moment: a tie can't reach that far.",
                          next: "Move the item within a day of the moment, then tie it.")
        }
        return tie
    }

    /// A tieable item's span, its tie and its own second at a timeline time (a clip's source second, else seconds from its start).
    struct Span {
        let start: Double
        let end: Double
        let tie: MomentTie?
        let source: (Double) -> Double
    }

    static func tieable(_ id: UUID, in state: TimelineState) -> Span? {
        if let clip = state.laneClips.first(where: { $0.id == id }) {
            guard clip.linkGroup == nil, clip.webMotion == nil else { return nil }
            let piece = TimelineLinkage.Piece(clip)
            return Span(start: clip.timelineStart, end: clip.timelineEnd, tie: clip.momentTie, source: piece.source(at:))
        }
        if let text = state.textOverlays.first(where: { $0.id == id }), text.motionPreset == nil {
            return Span(start: text.timelineStart, end: text.timelineEnd, tie: text.momentTie) { $0 - text.timelineStart }
        }
        if let shape = state.shapes.first(where: { $0.id == id }), shape.motionPreset == nil {
            return Span(start: shape.timelineStart, end: shape.timelineStart + shape.duration, tie: shape.momentTie) { $0 - shape.timelineStart }
        }
        if let filter = state.filters.first(where: { $0.id == id }) {
            return Span(start: filter.timelineStart, end: filter.timelineStart + filter.duration, tie: filter.momentTie) { $0 - filter.timelineStart }
        }
        if let cue = state.subtitleCues(of: .original).first(where: { $0.id == id }), state.subtitleCompanion?.cueMeta[id]?.provenance == nil {
            return Span(start: cue.start, end: cue.end, tie: state.subtitleCompanion?.cueMeta[id]?.tie) { $0 - cue.start }
        }
        return nil
    }

    /// Sets (or clears) one item's tie; a typed line gets the meta it lacked.
    static func set(_ tie: MomentTie?, on id: UUID, in state: inout TimelineState) {
        state.update(id) { $0.momentTie = tie }
        state.updateTextOverlay(id) { $0.momentTie = tie }
        state.updateShape(id) { $0.momentTie = tie }
        state.updateFilter(id) { $0.momentTie = tie }
        guard state.subtitleCues(of: .original).contains(where: { $0.id == id }), tie != nil || state.subtitleCompanion?.cueMeta[id] != nil else { return }
        if state.subtitleCompanion == nil { state.subtitleCompanion = SubtitleCompanion(origin: .imported) }
        var meta = state.subtitleCompanion?.cueMeta[id] ?? CueMeta(origin: .editedManually)
        meta.tie = tie
        state.subtitleCompanion?.cueMeta[id] = meta
    }
}
