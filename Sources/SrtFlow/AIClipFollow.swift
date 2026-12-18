import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - add_clips follow: land an item on a code shot's moment and tie it there
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 6.1–6.2): reading `follow: "<shot id>.<moment>"` and its refusals (never with start,
// hit_at, insert or sound=separate; a picture only on a video track above V1: V1 clips and linked pictures aren't tied), the moment's
// time before the item's awaits (the item's hit lands there, a sound effect's peak or the `hit` asked for, else its start: AITimelineTools'
// `land`), and inside the commit's perform the moment's time again (a shot moved meanwhile still gets it right) and the tie: anchor = the
// source second meant to land on the moment (one that couldn't, as near 0:00, is reported off it by the edit receipt), offset 0. What it doesn't: placing (AITimelineEdits.place), following later (rule 14).

@MainActor
enum AIClipFollow {
    struct Target {
        let shot: UUID
        let moment: String
        /// The moment's timeline time when the call was read.
        let at: Double
    }

    /// The item's `follow`, checked against the timeline as it is: a shot that shows that moment.
    static func target(_ entry: AIToolArguments, index: Int, insert: Bool, in state: TimelineState) throws -> Target? {
        guard let follow = try entry.string("follow") else { return nil }
        guard !entry.has("start"), !entry.has("hit_at") else { throw AIToolError("clips[\(index)]: follow lands the item itself; leave out start and hit_at.") }
        guard !insert else { throw AIToolError("clips[\(index)]: follow doesn't go with insert=true (inserting on V1 can move the shot): add it in its own call.") }
        guard try entry.string("sound") != "separate" else {
            throw AIToolError("clips[\(index)]: a picture with its own separated sound can't follow a moment (the two stay together): leave out sound=separate.")
        }
        let parts = follow.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let shot = state.clip(with: try AIShortIDs(state: state).resolve(parts[0])), shot.webMotion != nil else {
            throw AIToolError("clips[\(index)]: follow is shot_id.moment, with the id of a code shot (a web-motion clip).")
        }
        do { return Target(shot: shot.id, moment: parts[1], at: try AIMotionTies.momentTime(parts[1], of: shot)) } catch let refusal as AIMotionTies.Refusal {
            throw AIToolError("clips[\(index)]: \(refusal.message)")
        }
    }

    /// A picture that follows a moment goes on a video track above V1 (V1 clips aren't tied: moving V1 re-times the film).
    static func check(_ follow: Target?, isAudio: Bool, target: TrackDropTarget?, index: Int) throws {
        guard follow != nil, !isAudio else { return }
        switch target {
        case .overlay?, .newOverlayTop?, .insertOverlay?: return
        default: throw AIToolError("clips[\(index)]: a picture that follows a moment goes on a video track above V1: give track V2 or higher.")
        }
    }

    /// Inside the commit's perform, before placing: each following clip's start moved by how far its moment moved since the call was read.
    /// Returns each clip's anchor: the source second its plan lands on the moment (its hit, else its first second).
    @discardableResult
    static func adjust(_ plans: inout [AITimelineEdits.PlannedClip], _ targets: [UUID: Target], in state: TimelineState) -> [UUID: Double] {
        var anchors: [UUID: Double] = [:]
        for index in plans.indices {
            let clip = plans[index].clip
            guard let target = targets[clip.id], let now = momentTime(target, in: state), let start = plans[index].start else { continue }
            anchors[clip.id] = clip.sourceStart + (target.at - start) * clip.speed
            // Never before 0:00 (an audio track takes the start as it is): it lands later, off its moment, and is reported so.
            plans[index].start = max(0, start + (now - target.at))
        }
        return anchors
    }

    /// After placing: each following clip tied to its moment, its anchor the source second meant to land on it, offset 0 (never a clip that
    /// can't be). A clip that couldn't land there (its moment moved so near 0:00 meanwhile that it would start before it) is tied all the
    /// same and left where it landed: the edit receipt reports it off its moment (off_moment, before_start), never as on it.
    static func tie(_ targets: [UUID: Target], anchors: [UUID: Double] = [:], in state: inout TimelineState) {
        for (id, target) in targets {
            guard AIMotionTies.tieable(id, in: state) != nil, let clip = state.clip(with: id), let now = momentTime(target, in: state) else { continue }
            let anchor = anchors[id] ?? TimelineLinkage.Piece(clip).source(at: now)
            state.update(id) { $0.momentTie = MomentTie(shot: target.shot, moment: target.moment, anchor: anchor, offset: 0) }
        }
    }

    private static func momentTime(_ target: Target, in state: TimelineState) -> Double? {
        guard let shot = state.clip(with: target.shot), let second = TimelineMomentFollow.second(of: target.moment, in: shot) else { return nil }
        return TimelineLinkage.Piece(shot).time(atSource: second)
    }
}
