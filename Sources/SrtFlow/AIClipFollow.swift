import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - add_clips follow: land an item on a code shot's moment and tie it there
//
// Owns (docs/plans/2026-12-18-code-shots.md, section 6.2): reading `follow: "<shot id>.<moment>"` (never with start or hit_at, never for
// an image), the moment's time before the item's awaits (it is landed there like hit_at: its hit, a sound effect's peak or the strongest
// accent), and inside the commit's perform the moment's time again (a shot moved meanwhile still gets it right) and the tie: anchor = the
// source second that landed on the moment, offset 0. What it doesn't: placing (AITimelineEdits.place), following later (rule 14).

@MainActor
enum AIClipFollow {
    struct Target {
        let shot: UUID
        let moment: String
        /// The moment's timeline time when the call was read.
        let at: Double
    }

    /// The item's `follow`, checked against the timeline as it is: a shot that shows that moment.
    static func target(_ entry: AIToolArguments, index: Int, in state: TimelineState) throws -> Target? {
        guard let follow = try entry.string("follow") else { return nil }
        guard !entry.has("start"), !entry.has("hit_at") else { throw AIToolError("clips[\(index)]: follow lands the item itself; leave out start and hit_at.") }
        let parts = follow.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let shot = state.clip(with: try AIShortIDs(state: state).resolve(parts[0])), shot.webMotion != nil else {
            throw AIToolError("clips[\(index)]: follow is shot_id.moment, with the id of a code shot (a web-motion clip).")
        }
        do {
            let probe = try AIMotionTies.tie(UUID(), to: parts[1], of: shot, in: state)
            _ = probe
        } catch let refusal as AIMotionTies.Refusal where refusal.reason != "not_tieable" {
            throw AIToolError("clips[\(index)]: \(refusal.message)")
        } catch {}
        let second = TimelineMomentFollow.second(of: parts[1], in: shot) ?? 0
        return Target(shot: shot.id, moment: parts[1], at: TimelineLinkage.Piece(shot).time(atSource: second))
    }

    /// Inside the commit's perform, before placing: each following clip's start moved by how far its moment moved since the call was read.
    static func adjust(_ plans: inout [AITimelineEdits.PlannedClip], _ targets: [UUID: Target], in state: TimelineState) {
        for index in plans.indices {
            guard let target = targets[plans[index].clip.id], let now = momentTime(target, in: state), let start = plans[index].start else { continue }
            plans[index].start = start + (now - target.at)
        }
    }

    /// After placing: each following clip tied to its moment, its anchor the source second that landed on it.
    static func tie(_ targets: [UUID: Target], in state: inout TimelineState) {
        for (id, target) in targets {
            guard let clip = state.clip(with: id), let now = momentTime(target, in: state) else { continue }
            let anchor = TimelineLinkage.Piece(clip).source(at: now)
            state.update(id) { $0.momentTie = MomentTie(shot: target.shot, moment: target.moment, anchor: anchor, offset: 0) }
        }
    }

    private static func momentTime(_ target: Target, in state: TimelineState) -> Double? {
        guard let shot = state.clip(with: target.shot), let second = TimelineMomentFollow.second(of: target.moment, in: shot) else { return nil }
        return TimelineLinkage.Piece(shot).time(atSource: second)
    }
}
