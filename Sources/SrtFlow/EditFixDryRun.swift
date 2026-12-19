import Foundation
import SrtFlowShared

// MARK: - A fix's dry run: edit_clip's own edit and the whole settled transaction on a copy, then the shared test (plan section 8)
//
// What it covers: each proposed fix (EditFixes) applied to a copy of the timeline the way edit_clip applies the same field
// (`AIClipEdit.apply`: linked partners follow unless `alone`; a cut on V1 moves with a ripple, so what follows makes room or
// closes up and no black opens; elsewhere an overlap is refused), then settled exactly as `perform` settles
// a change (TimelineSettlement: magnet, linkage, shapes, track colors), snapshot with the same media keys and diffed with the
// shared snapshot code against the state it started from; `EditFixes.refusal` decides. A fix that passes becomes the start of
// the next one, so the last state is what all the ready fixes together make, already settled: what is applied is exactly what
// was checked. The values the App owns are set here: a click fix's fade is the shortest the audio-fade clamp allows
// (`FadeWindow.clamped`: the target, shorter on a short clip; none below 2 ms); a sound slid back starts from the clip's own
// start. What each clip's edit may change (`allowed`) is read from the edit before it settles: the seconds a clip's ends moved
// or a fade covers, or the whole sound clip a resync slides; clips a ripple only moved need nothing (an explained shift).
// Blocking (snapshots, diffs): runs off the main thread. What it doesn't: proposing fixes or the test itself (SrtFlowShared),
// applying for real (EditFixApply).

enum EditFixDryRun {
    /// What a dry run is measured with: frozen with the receipt (the media keys, the word revision, the state before the round,
    /// where sounds came from), and what the person changed by hand (refreshed when the fixes are applied).
    struct Inputs: Sendable {
        var keys: EditAssetKeys
        var words: WordRevision
        var roundBefore: EditSnapshot
        var provenance: AIListenVoicePlan.Provenance
        var tolerances: EditTolerances
        var linkage: Bool
        var handsOff: [HandsOffRange]
    }

    struct Result: Sendable {
        var ready: [FixProposal]
        var held: [HeldFix]
        /// Every ready fix applied and settled.
        var state: TimelineState
    }

    /// The fixes that pass, in order, on `state` (`base`: its snapshot when already taken with these keys).
    static func run(_ proposals: [FixProposal], on state: TimelineState, base: EditSnapshot?, inputs: Inputs) -> Result {
        var current = state
        var snapshot = base ?? EditSnapshotAdapter.snapshot(of: state, keys: inputs.keys, provenance: inputs.provenance)
        var ready: [FixProposal] = [], held: [HeldFix] = []
        for var proposal in proposals {
            do {
                let raw = try edit(&proposal, on: current, linkage: inputs.linkage)
                var settled = raw
                TimelineSettlement.settle(&settled, after: current, linkage: inputs.linkage, deletesContent: false)
                let clips = Set(current.allClips.filter { raw.clip(with: $0.id) != $0 }.map(\.id.uuidString))
                let next = EditSnapshotAdapter.snapshot(of: settled, keys: inputs.keys, provenance: inputs.provenance)
                let diff = EditDiff.make(before: snapshot, after: next, tolerances: inputs.tolerances)
                let own = allowed(current, raw, keys: inputs.keys, sliding: proposal.fix.field == .start ? proposal.fix.clip : nil)
                if let reason = EditFixes.refusal(proposal, dryRun: diff, allowed: own, clips: clips,
                                                  words: inputs.words, handsOff: inputs.handsOff, roundBefore: inputs.roundBefore) {
                    held.append(hold(proposal, reason))
                    continue
                }
                (current, snapshot) = (settled, next)
                ready.append(proposal)
            } catch let error as AIToolError {
                held.append(hold(proposal, .cantApply(error.message)))
            } catch {
                held.append(hold(proposal, .cantApply("it would overlap another clip on its track")))
            }
        }
        return Result(ready: ready, held: held, state: current)
    }

    private static func hold(_ proposal: FixProposal, _ reason: HeldFix.Reason) -> HeldFix {
        HeldFix(id: proposal.fix.id, kind: proposal.fix.kind, track: proposal.fix.track, at: proposal.fix.at, clip: proposal.fix.clip,
                reason: reason)
    }

    /// The fix applied as edit_clip applies that field, not yet settled; the values the App owns written into the fix.
    static func edit(_ proposal: inout FixProposal, on state: TimelineState, linkage: Bool) throws -> TimelineState {
        guard let id = UUID(uuidString: proposal.fix.clip), let clip = state.clip(with: id) else {
            throw AIToolError("its clip is no longer on the timeline")
        }
        var change = AIClipChange()
        switch proposal.fix.field {
        case .sourceIn:
            proposal.fix.from = clip.sourceStart
            change.sourceIn = proposal.fix.to
            change.ripple = true   // on V1 what follows makes room or closes up (edit_clip's ripple); elsewhere no effect
        case .sourceOut:
            proposal.fix.from = clip.sourceStart + clip.sourceDuration
            change.sourceOut = proposal.fix.to
            change.ripple = true
        case .fadeIn, .fadeOut:
            let head = proposal.fix.field == .fadeIn
            guard (head ? clip.fadeInDuration : clip.fadeOutDuration) <= 0 else { throw AIToolError("its edge already has a fade") }
            // The shortest fade the clamp allows: the target, shortened on a short clip (the clip's other fade stays as it is).
            let window = FadeWindow.clamped(fadeIn: head ? proposal.fix.to : clip.fadeInDuration,
                                            fadeOut: head ? clip.fadeOutDuration : proposal.fix.to, span: clip.timelineDuration)
            let fade = head ? window.fadeIn : window.fadeOut
            guard fade >= 0.002 else { throw AIToolError("its clip is too short for a fade") }
            proposal.fix.to = fade
            if head { change.fadeIn = fade } else { change.fadeOut = fade }
        case .start:
            let delta = proposal.fix.to - proposal.fix.from
            proposal.fix.from = clip.timelineStart
            proposal.fix.to = clip.timelineStart + delta
            change.start = proposal.fix.to
            change.alone = true   // the sound alone: its picture stays where it is
        }
        return try AIClipEdit.apply(change, to: id, linkage: linkage, stillDuration: StillImageClipFactory.stillDuration, in: state)
    }

    /// What the edit may change, per clip it changed, in each clip's media identity's seconds. `sliding`: the sound clip a resync
    /// slides whole (any other clip that only moved, as a ripple moves what follows, gets nothing: its shift is explained).
    static func allowed(_ before: TimelineState, _ after: TimelineState, keys: EditAssetKeys, sliding: String?) -> [HandsOffRange] {
        var result: [HandsOffRange] = []
        for old in before.allClips {
            guard let new = after.clip(with: old.id), new != old else { continue }
            // Named only for a clip that gets something: what a ripple only moved may be twenty code shots.
            var named: EditAssetKeys.Key?
            func add(_ a: Double, _ b: Double) {
                let key = named ?? keys.key(for: new)
                named = key
                result.append(HandsOffRange(asset: key.asset, file: key.file,
                                            source: SourceSpan(start: min(a, b) + key.offset, end: max(a, b) + key.offset)))
            }
            let oldEnd = old.sourceStart + old.sourceDuration, newEnd = new.sourceStart + new.sourceDuration
            let sameWindow = abs(new.sourceStart - old.sourceStart) <= 1e-9 && abs(newEnd - oldEnd) <= 1e-9
            if sameWindow, abs(new.timelineStart - old.timelineStart) > 1e-9 {
                if old.id.uuidString == sliding { add(new.sourceStart, newEnd) }   // a sound slid back in step, whole
                continue
            }
            if abs(new.sourceStart - old.sourceStart) > 1e-9 { add(old.sourceStart, new.sourceStart) }
            if abs(newEnd - oldEnd) > 1e-9 { add(oldEnd, newEnd) }
            if new.fadeInDuration != old.fadeInDuration {
                add(new.sourceStart, new.sourceStart + max(new.fadeInDuration, old.fadeInDuration) * new.speed)
            }
            if new.fadeOutDuration != old.fadeOutDuration {
                add(newEnd - max(new.fadeOutDuration, old.fadeOutDuration) * new.speed, newEnd)
            }
        }
        return result
    }
}
