import Foundation
import SrtFlowCore
import SrtFlowShared
@testable import SrtFlow

private typealias S = ShotCase

// Ties in the edit receipt, on real App objects (docs/plans/2026-12-18-code-shots.md sections 6 and 9; Codex CXSHOTS5): what the AI's own
// ties, the timeline's own splits and a real commit's bookkeeping and linkage leave behind, read through the real adapter.
// - set_motion ties alone (AIMotionTies): nothing moves, and each tie made, changed or removed is a change;
// - the page's hit: what is tied to it follows it, or is left off it, like a declared moment's;
// - a split of the shot, a split of the tied clip, and the undo of each: no change at all;
// - a tied picture dragged to V1 loses its tie and is still there: untied, never gone;
// - what moves with a tied item is named with it, once: a translation made from two tied lines (Codex CXSHOTS4 C8), a tied narration's
//   lines and the translation that is their words.

@MainActor
func runShotTieChecks(_ checks: Checks, media: Media) throws {
    try checkTiesAlone(checks, media: media)
    checkHitTies(checks, media: media)
    checkSplits(checks, media: media)
    checkPictureToV1(checks, media: media)
    checkUpscaledTie(checks, media: media)
    checkFollowers(checks, media: media)
}

/// "<kind> <change> <moment>" of each tie the receipt lists.
private func ties(_ receipt: EditReceipt) -> Set<String> {
    Set(receipt.moments?.ties.map { "\($0.kind) \($0.change.rawValue) \($0.moment)" } ?? [])
}

@MainActor
private func checkTiesAlone(_ checks: Checks, media: Media) throws {
    let tied = S.scene(media, shot: S.shot()), shot = tied.overlayTracks[0].clips[0]
    let items = [tied.audioTracks[0].clips[0].id, tied.textOverlays[0].id, tied.subtitleCues(of: .original)[0].id]
    /// `state` with each item's tie as set_motion ties sets it, settled as its commit is.
    func set(_ moment: String?, on ids: [UUID], in state: TimelineState) throws -> TimelineState {
        var next = state
        for id in ids { AIMotionTies.set(try moment.map { try AIMotionTies.tie(id, to: $0, of: shot, in: state) }, on: id, in: &next) }
        TimelineSettlement.settle(&next, after: state, linkage: true, deletesContent: false)
        return next
    }
    let free = try set(nil, on: items, in: tied), again = try set("land", on: items, in: free)
    let made = S.made(free, again), removed = S.made(again, free)
    checks.require(ties(made) == ["clip made land", "text made land", "subtitle made land"] && made.counts.changed == 3,
                   "ties made where the items stand are three changes: \(String(describing: made.moments)) \(made.counts)")
    checks.require(ties(removed) == ["clip removed land", "text removed land", "subtitle removed land"] && removed.counts.changed == 3,
                   "and untying them three: \(String(describing: removed.moments)) \(removed.counts)")
    let other = S.made(again, try set("crack", on: [items[1]], in: again))
    checks.require(ties(other) == ["text changed crack"] && other.moments?.ties.first?.wasMoment == "land",
                   "a tie to another moment is one, and says which it was: \(String(describing: other.moments))")
    checks.require(S.made(again, try set("land", on: items, in: again)).moments == nil, "tying them again to what they are tied to is none")
    // A muted effect, which the audio engine's list of what plays leaves out, is on the timeline all the same.
    func muted(_ state: TimelineState) -> TimelineState {
        var next = state
        next.audioTracks[0].clips[0].isMuted = true
        return next
    }
    let quiet = muted(free)
    checks.require(ties(S.made(quiet, try set("land", on: [items[0]], in: quiet))) == ["clip made land"], "a tie on a muted clip is told")
    let untied = S.made(again, muted(try set(nil, on: [items[0]], in: again)))
    checks.require(ties(untied) == ["clip removed land"] && untied.moments?.nearMoment.isEmpty == true,
                   "untied and muted: still there, never gone: \(String(describing: untied.moments))")
}

@MainActor
private func checkHitTies(_ checks: Checks, media: Media) {
    // The page's hit (its record's own time: ties and follow name it "hit", a page never declares it) at 2 s, the effect tied to it; a
    // re-render puts it at 1.5 s (Codex CXSHOTS5 B2: the receipt couldn't resolve such a tie).
    let s = S.shot(hit: 2)
    var before = S.scene(media, shot: s)
    before.audioTracks[0].clips[0].momentTie = MomentTie(shot: s.id, moment: "hit", anchor: 0, offset: 0)
    let on = S.made(before, S.rerendered(before, land: 2, hit: 1.5, linkage: true), linkage: true)
    checks.require(on.moments?.followed.map { "\($0.kind) \($0.moment) \($0.shift)" } == ["clip hit -0.5"] && on.moves.isEmpty,
                   "an item tied to the page's hit followed it: \(String(describing: on.moments?.followed)) \(on.moves)")
    let off = S.made(before, S.rerendered(before, land: 2, hit: 1.5, linkage: false), linkage: false)
    checks.require(off.moments?.offMoment.map { "\($0.kind) \($0.moment) \($0.why ?? "nil")" } == ["clip hit linkage_off"],
                   "left behind it is off it, and why: \(String(describing: off.moments?.offMoment))")
}

@MainActor
private func checkSplits(_ checks: Checks, media: Media) {
    // An effect whose second 0.4 is on "land" (3 s): split at 2.8 s its right piece holds it; the shot split at 2 s before its moment.
    var before = S.scene(media, shot: S.shot())
    before.audioTracks[0].clips[0].timelineStart = 2.6
    before.audioTracks[0].clips[0].momentTie?.anchor = 0.4
    let shot = before.overlayTracks[0].clips[0].id, effect = before.audioTracks[0].clips[0].id
    func split(_ id: UUID, at time: Double, in state: TimelineState) -> TimelineState {
        var next = state
        next.split(clipID: id, at: time)
        TimelineSettlement.settle(&next, after: state, linkage: true, deletesContent: false)
        return next
    }
    let cut = split(shot, at: 2, in: before), both = split(effect, at: 2.8, in: cut)
    checks.require(cut.overlayTracks[0].clips.count == 2 && both.audioTracks[0].clips.count == 2
                    && both.audioTracks[0].clips.last?.momentTie?.shot == cut.overlayTracks[0].clips.last?.id,
                   "the split pieces: the tie names the shot's right piece and is on the effect's")
    for (name, from, to) in [("the shot split", before, cut), ("its undo", cut, before), ("the tied effect split too", before, both), ("both undone", both, before)] {
        let receipt = S.made(from, to, linkage: true)
        checks.require(receipt.moments == nil, "\(name) changes nothing: \(String(describing: receipt.moments))")
    }
    // Split at 2 s with the right piece a second later in the same change, as a freeze or an insert leaves it: the effect follows "land".
    var apart = before
    apart.split(clipID: shot, at: 2)
    let right = apart.overlayTracks[0].clips[1].id
    apart.update(right) { $0.timelineStart += 1 }
    TimelineSettlement.settle(&apart, after: before, linkage: true, deletesContent: false)
    let carried = S.made(before, apart, linkage: true)
    checks.require(Set(carried.moments?.followed.map(\.kind) ?? []) == ["clip", "text", "subtitle", "translation"]
                    && carried.moments?.followed.allSatisfy { $0.shift == 1 } == true && ties(carried).isEmpty
                    && carried.moments?.appeared.isEmpty == true && carried.moments?.notShown.isEmpty == true,
                   "a moment carried away with its half of the shot is the same one, and its ties: \(String(describing: carried.moments))")
}

@MainActor
private func checkPictureToV1(_ checks: Checks, media: Media) {
    // A picture on V3 tied to "land", dragged down to V1, where it starts at the same second (the magnet is off).
    var before = S.scene(media, shot: S.shot())
    before.mainClips = []
    var picture = media.talkClip(from: 0, to: 2, at: 3)
    picture.momentTie = MomentTie(shot: before.overlayTracks[0].clips[0].id, moment: "land", anchor: 0, offset: 0)
    before.overlayTracks.append(EditLane(clips: [picture]))
    var after = before
    after.overlayTracks[1].clips = []
    after.mainClips = [picture]
    TimelineSettlement.settle(&after, after: before, linkage: true, deletesContent: false)
    checks.require(after.mainClips.first?.momentTie == nil, "V1's clips aren't tied: the bookkeeping unties it")
    let receipt = S.made(before, after, linkage: true)
    checks.require(receipt.moments?.nearMoment.isEmpty == true && ties(receipt) == ["clip removed land"],
                   "still there and still on the moment: untied, never gone: \(String(describing: receipt.moments))")
}

@MainActor
private func checkUpscaledTie(_ checks: Checks, media: Media) {
    // A picture on V3 shown from its upscaled movie (its original's second 1 is the movie's second 0), its second 0.5 tied to "land": the
    // tie and the piece count the original's seconds alike, so untied where it stands it is still on the moment.
    var before = S.scene(media, shot: S.shot())
    var picture = media.talkClip(from: 0, to: 2, at: 2.5)
    picture.sourceURL = media.work.appendingPathComponent("talk 2x.mov")
    picture.upscale = ClipUpscaleRecord(originalURL: media.talk, sourceOffset: 1, tier: "2x", originalInfo: media.talkInfo)
    picture.momentTie = MomentTie(shot: before.overlayTracks[0].clips[0].id, moment: "land", anchor: 0.5, offset: 0)
    before.overlayTracks.append(EditLane(clips: [picture]))
    var after = before
    after.overlayTracks[1].clips[0].momentTie = nil
    let receipt = S.made(before, after)
    checks.require(receipt.moments?.nearMoment.isEmpty == true && ties(receipt) == ["clip removed land"],
                   "an upscaled picture's tied second is read in its original's seconds: \(String(describing: receipt.moments))")
}

@MainActor
private func checkFollowers(_ checks: Checks, media: Media) {
    // Two lines tied to "land" (one half a second after it) and the translation made from both; a narration tied to it with two lines of its
    // own and their translation. The re-render moves "land" from 3 to 2.5 s: all of it moves by as much, each named once.
    let s = S.shot()
    var before = TimelineState()
    before.mainClips = [media.talkClip()]
    before.overlayTracks = [EditLane(clips: [s])]
    var narration = EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 2, timelineStart: 3)
    narration.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0)
    before.audioTracks = [EditLane(clips: [narration])]
    let typed = [SubtitleCue(start: 3, end: 3.5, text: "it"), SubtitleCue(start: 3.5, end: 4, text: "lands")]
    let spoken = [SubtitleCue(start: 3.1, end: 3.9, text: "and the"), SubtitleCue(start: 4, end: 4.9, text: "dust settles")]
    let both = SubtitleCue(start: 3, end: 4, text: "aterriza"), said = SubtitleCue(start: 3.1, end: 4.9, text: "y el polvo se posa")
    before.subtitle = SubtitleDocumentModel(cues: (typed + spoken).sorted { $0.start < $1.start })
    var companion = SubtitleCompanion(translation: SubtitleDocumentModel(cues: [both, said]))
    for (index, line) in typed.enumerated() {
        companion.cueMeta[line.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: Double(index) * 0.5))
    }
    for line in spoken { companion.cueMeta[line.id] = CueMeta(provenance: CueProvenance(clipID: narration.id, sourceStart: line.start - 3, sourceEnd: line.end - 3)) }
    companion.translationLinks[both.id] = TranslationLink(sourceIDs: typed.map(\.id), sourceText: "it lands")
    companion.translationLinks[said.id] = TranslationLink(sourceIDs: spoken.map(\.id), sourceText: "and the dust settles")
    before.subtitleCompanion = companion
    let receipt = S.made(before, S.rerendered(before, land: 1.5, linkage: true), linkage: true)
    let followed = (receipt.moments?.followed ?? []).map(\.item)
    checks.require(followed.count == 7 && Set(followed) == Set(([narration.id] + (typed + spoken + [both, said]).map(\.id)).map(\.uuidString)),
                   "what moved with the moment, each once: \(String(describing: receipt.moments?.followed))")
    checks.require(receipt.items.isEmpty && receipt.moves.isEmpty, "so none of it is an unexplained change: \(receipt.items) \(receipt.moves)")
    checks.require(receipt.summary.contains("3 tied item(s) moved with their moment, 4 subtitle line(s) with them"),
                   "three are tied, four went along with them: \(receipt.summary)")
}
