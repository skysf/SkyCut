import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - add_clips follow: land an item on a code shot's moment and tie it there
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 6.1–6.2): reading `follow: "<shot id>.<moment>"` and its refusals (never with start,
// hit_at, insert or sound=separate; a picture only on a video track above V1: V1 clips and linked pictures aren't tied), the moment's
// time before the item's awaits (the item's hit lands there, a sound effect's peak or the `hit` asked for, else its start: AITimelineTools'
// `land`), and right before the commit, after every await: the moment again (still there and shown, else the call is refused; Codex
// CXSHOTS4 C11), the item's landing worked out again from its time now (`land`: its head trimmed when it would start before 0:00, as
// hit_at does; CXSHOTS6 R6, R7) and, once placed, the tie: anchor = the source second on the moment, offset 0. Every refusal has one
// reason code and a next step. What it doesn't: placing (AITimelineEdits.place), following later (rule 14).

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
        guard entry.has("follow") else { return nil }
        guard let follow = (try? entry.string("follow")).flatMap({ $0 }) else {
            throw AIToolError.refusal("clips[\(index)]: follow is text, shot_id.moment.", reason: "follow_invalid", next: "Write follow as \"shot_id.moment\".")
        }
        let alone = "Leave out start, hit_at, insert and sound=separate on an item that follows a moment."
        guard !entry.has("start"), !entry.has("hit_at") else {
            throw AIToolError.refusal("clips[\(index)]: follow lands the item itself; leave out start and hit_at.", reason: "follow_with_other", next: alone)
        }
        guard !insert else {
            throw AIToolError.refusal("clips[\(index)]: follow doesn't go with insert=true (inserting on V1 can move the shot): add it in its own call.",
                                      reason: "follow_with_other", next: alone)
        }
        guard (try? entry.string("sound")).flatMap({ $0 }) != "separate" else {
            throw AIToolError.refusal("clips[\(index)]: a picture with its own separated sound can't follow a moment (the two stay together): "
                                      + "leave out sound=separate.", reason: "follow_with_other", next: alone)
        }
        let parts = follow.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = try? AIShortIDs(state: state).resolve(parts[0]), let shot = state.clip(with: id), shot.webMotion != nil else {
            throw AIToolError.refusal("clips[\(index)]: follow is shot_id.moment, with the id of a code shot (a web-motion clip).",
                                      reason: "not_a_shot", next: "Read get_timeline: a code shot's id and its moments, then add again.")
        }
        return Target(shot: shot.id, moment: parts[1], at: try moment(parts[1], of: shot, index: index))
    }

    /// The moment's time now, or the refusal: one reason code and what to do instead.
    private static func moment(_ name: String, of shot: EditClip, index: Int) throws -> Double {
        do { return try AIMotionTies.momentTime(name, of: shot) } catch let refusal as AIMotionTies.Refusal {
            throw AIToolError.refusal("clips[\(index)]: \(refusal.message)", reason: refusal.reason, next: refusal.next)
        }
    }

    /// For the checks only: runs on the main actor right before the moments are looked at again for the commit.
    static var beforeCommitForChecks: (@MainActor () -> Void)?

    /// Right before the commit, after every await: each followed moment is still there and shown (a shot changed meanwhile, a moment
    /// gone or trimmed out), else nothing is added (Codex CXSHOTS4 C11).
    static func revalidate(_ targets: [Int: Target], in project: VideoEditProject) throws {
        guard !targets.isEmpty else { return }
        beforeCommitForChecks?()
        let state = project.state
        for (index, target) in targets.sorted(by: { $0.key < $1.key }) {
            guard let shot = state.clip(with: target.shot), shot.webMotion != nil else {
                throw AIToolError.refusal("clips[\(index)]: the code shot it follows is gone.", reason: "moment_unknown",
                                          next: "Read get_timeline: a code shot's id and its moments, then add again.")
            }
            _ = try moment(target.moment, of: shot, index: index)
        }
    }

    /// A picture that follows a moment goes on a video track above V1 (V1 clips aren't tied: moving V1 re-times the film).
    static func check(_ follow: Target?, isAudio: Bool, target: TrackDropTarget?, index: Int) throws {
        guard follow != nil, !isAudio else { return }
        switch target {
        case .overlay?, .newOverlayTop?, .insertOverlay?: return
        default:
            throw AIToolError.refusal("clips[\(index)]: a picture that follows a moment goes on a video track above V1: give track V2 or higher.",
                                      reason: "not_tieable", next: "Give the picture track V2 or higher.")
        }
    }

    /// Right before the commit, from the state it will change: each following item's landing worked out again when its moment is somewhere
    /// else by now (a shot moved or drawn again while the item was prepared), from the source_in the AI asked for: the second meant to land
    /// (its hit, else its first second) lands on the moment, its head trimmed when it would start before 0:00, as hit_at does, and back when
    /// there is room now. Refused, nothing added, when too little of the item is left or the project couldn't keep its tie (Codex CXSHOTS6 R6,
    /// R7). Returns each item's anchor.
    static func land(_ plans: inout [AITimelineEdits.PlannedClip], _ landings: inout [UUID: AIClipHit.Landing], _ targets: [UUID: Target],
                     items: [UUID: Int], in state: TimelineState) throws -> [UUID: Double] {
        var anchors: [UUID: Double] = [:]
        for index in plans.indices {
            var clip = plans[index].clip
            guard let target = targets[clip.id], let item = items[clip.id], let now = momentTime(target, in: state) else { continue }
            // Without a hit its first second lands. (add_clips places at speed 1: source seconds are timeline seconds, as in AIClipHit's rule.)
            let before = landings[clip.id] ?? AIClipHit.Landing(start: target.at, sourceIn: clip.sourceStart, hit: clip.sourceStart, asked: clip.sourceStart)
            guard MomentTie(shot: target.shot, moment: target.moment, anchor: before.hit, offset: 0).isStorable else {
                throw AIToolError.refusal("clips[\(item)]: the second meant to land on \(target.moment) is more than a day into the file: a tie can't reach it.",
                                          reason: "too_far", next: "Place it with hit_at on the moment's time (get_timeline) instead of follow.")
            }
            anchors[clip.id] = before.hit
            if now != target.at {
                let landing = before.on(now)
                if landing.sourceIn != clip.sourceStart {
                    let end = clip.sourceStart + clip.sourceDuration, trimmed = landing.sourceIn > clip.sourceStart
                    (clip.sourceStart, clip.sourceDuration) = (landing.sourceIn, end - landing.sourceIn)
                    guard !trimmed || clip.timelineDuration >= TimelineTrim.clipMinimumDuration else {
                        throw AIToolError.refusal("clips[\(item)]: \(target.moment) is now at \(String(format: "%.2f", now)) s, too early for it: "
                                                  + "almost all of it would be trimmed before 0:00.", reason: "moment_too_early",
                                                  next: "Move the shot later, or add it with start instead of follow.")
                    }
                }
                (plans[index].clip, plans[index].start) = (clip, landing.start)
                if landings[clip.id] != nil { landings[clip.id] = landing }
            }
            // The second to tie must be in what plays of the file: hit_at takes one a few hundredths outside (a file's rounded length), but a
            // tie there is gone with the first change (Codex CXSHOTS7 B5).
            let from = clip.sourceStart, to = clip.sourceStart + clip.sourceDuration
            guard before.hit >= from - TimelineMomentFollow.epsilon, before.hit <= to + TimelineMomentFollow.epsilon else {
                let (hit, window) = (String(format: "%.3f", before.hit), String(format: "%.3f to %.3f", from, to))
                throw AIToolError.refusal("clips[\(item)]: the hit at \(hit) s is outside what plays of it (\(window) s), so it can't be tied to \(target.moment).",
                                          reason: "hit_outside", next: "Give a hit inside source_in and source_out, or widen them to take it in.")
            }
        }
        return anchors
    }

    /// The video track of each following picture as the timeline is now: one that is hidden, or gone since the call was read, would send it
    /// back to V1, where nothing can be tied, so it goes to a new track on top (Codex CXSHOTS7 B6). Returns why, where the track is hidden.
    static func raise(_ plans: inout [AITimelineEdits.PlannedClip], _ targets: [UUID: Target], in state: TimelineState) -> [UUID: AITrackLanding.Note] {
        var notes: [UUID: AITrackLanding.Note] = [:]
        for index in plans.indices where targets[plans[index].clip.id] != nil {
            guard case .overlay(let lane)? = plans[index].target else { continue }
            let there = state.overlayTracks.indices.contains(lane) ? state.overlayTracks[lane] : nil
            guard there?.isHidden ?? true else { continue }
            plans[index].target = .newOverlayTop
            if let there { notes[plans[index].clip.id] = .init(wanted: .lane(there.id), reason: .hidden) }
        }
        return notes
    }

    /// The call's result, tried on a copy of the timeline and settled, still has every tie: an item that would lose its own at once (a place
    /// that can't hold one) refuses the call, nothing added, instead of a follow that follows nothing (B6).
    static func requireTies(_ targets: [UUID: Target], items: [UUID: Int], in landed: TimelineState) throws {
        for (id, target) in targets where landed.clip(with: id)?.momentTie == nil {
            throw AIToolError.refusal("clips[\(items[id] ?? 0)]: it would land where nothing can be tied, so it wouldn't follow \(target.moment).",
                                      reason: "not_tieable", next: "Give a picture a video track above V1 that has room (new_video), or add it with start instead of follow.")
        }
    }

    /// After placing: each following clip tied to its moment, its anchor the source second `land` put on it, offset 0 (never a clip that
    /// can't be tied).
    static func tie(_ targets: [UUID: Target], anchors: [UUID: Double], in state: inout TimelineState) {
        for (id, target) in targets {
            guard AIMotionTies.tieable(id, in: state) != nil, state.clip(with: id) != nil, let anchor = anchors[id] else { continue }
            state.update(id) { $0.momentTie = MomentTie(shot: target.shot, moment: target.moment, anchor: anchor, offset: 0) }
        }
    }

    private static func momentTime(_ target: Target, in state: TimelineState) -> Double? {
        guard let shot = state.clip(with: target.shot), let second = TimelineMomentFollow.second(of: target.moment, in: shot) else { return nil }
        return TimelineLinkage.Piece(shot).time(atSource: second)
    }
}
