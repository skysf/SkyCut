import Foundation
import SrtFlowCore
import SrtFlowShared
@testable import SrtFlow

// No false "unchanged" (Codex CXRCPT1 sweep (a), docs/architecture/edit-receipt.md "Every stored field"):
// - every stored field of TimelineState, EditClip, EditLane, the subtitle cue, document and companion, texts, shapes, filters, a code
//   shot's record, its provenance with its method and moments, and a tie is in EditSnapshotFields, compared or left out with a reason; a
//   new field is red until it is classified, and a table naming a field that is gone is red too;
// - each of the fields CXRCPT1 found unseen now shows: a transition's kind at the same length, an entrance or exit split
//   off its clip (no change at all), a hidden cue, a translated line, the subtitles' visibility and style, the master moved
//   by 0.0004, two picture lanes swapped.

@MainActor
func runFieldChecks(_ checks: Checks, media: Media) throws {
    func covered(_ name: String, _ value: Any, _ table: [String: EditSnapshotFields.Use]) {
        // A boxed field (`Boxed`) shows under its name with a leading underscore.
        let fields = Set(Mirror(reflecting: value).children.compactMap(\.label).map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 })
        let missing = fields.subtracting(table.keys).sorted(), stale = Set(table.keys).subtracting(fields).sorted()
        checks.require(missing.isEmpty, "\(name): every stored field is compared or left out with a reason; not classified: \(missing)")
        checks.require(stale.isEmpty, "\(name): the table names only fields \(name) has; gone: \(stale)")
    }
    covered("TimelineState", TimelineState(), EditSnapshotFields.timeline)
    covered("EditClip", media.talkClip(), EditSnapshotFields.clip)
    covered("EditLane", EditLane(clips: []), EditSnapshotFields.lane)
    covered("SubtitleCue", SubtitleCue(), EditSnapshotFields.cue)
    covered("SubtitleDocumentModel", SubtitleDocumentModel(format: .srt), EditSnapshotFields.subtitleDocument)
    covered("SubtitleCompanion", SubtitleCompanion(), EditSnapshotFields.companion)
    covered("CueMeta", CueMeta(), EditSnapshotFields.cueMeta)
    covered("TextOverlay", TextOverlay(text: "T", timelineStart: 0, duration: 1, row: 0), EditSnapshotFields.text)
    covered("ShapeAnnotation", ShapeAnnotation(kind: .rectangle, timelineStart: 0, duration: 1), EditSnapshotFields.shape)
    covered("FilterClip", FilterClip(preset: .coldIron, strength: 1, timelineStart: 0, duration: 1, layer: 0), EditSnapshotFields.filter)
    covered("WebMotionClipRecord", WebMotionClipRecord(page: "", fps: 24), EditSnapshotFields.motionRecord)
    covered("WebMotionClipProvenance", WebMotionClipProvenance(fingerprint: "", renderer: 0, macOS: "", webKit: ""),
            EditSnapshotFields.motionProvenance)
    covered("WebMotionClipParts", WebMotionClipParts.unreadable, EditSnapshotFields.motionParts)
    covered("WebMotionClipParts.Part", WebMotionClipParts.Part(start: 0, end: 1, encode: 0, drawn: ""), EditSnapshotFields.motionPart)
    covered("WebMotionClipMethod", WebMotionClipMethod(used: "", wanted: ""), EditSnapshotFields.motionMethod)
    covered("WebMotionClipMoment", WebMotionClipMoment(name: "", frame: 0, time: 0), EditSnapshotFields.motionMoment)
    covered("MomentTie", MomentTie(shot: UUID(), moment: "", anchor: 0, offset: 0), EditSnapshotFields.momentTie)
    // Every key a clip writes to the project file is classified too (a field written under another name would slip by).
    if let data = try? VideoEditProjectIO.makeEncoder().encode(media.talkClip()),
       let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
        let unknown = Set(object.keys).subtracting(EditSnapshotFields.clip.keys).sorted()
        checks.require(unknown.isEmpty, "every key of a clip in the project file is classified; not: \(unknown)")
    }
    try checkFieldsShow(checks, media: media)
}

/// The diff of two timelines through the real adapter, with the take's identity proven.
@MainActor
private func diff(_ before: TimelineState, _ after: TimelineState, media: Media) throws -> EditDiff {
    var keys = EditAssetKeys()
    keys.hashes[media.talk.standardizedFileURL.path] = try media.talkHash
    return EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: keys),
                         after: EditSnapshotAdapter.snapshot(of: after, keys: keys), tolerances: EditReceiptAnalysis.tolerances)
}

@MainActor
private func checkFieldsShow(_ checks: Checks, media: Media) throws {
    var two = TimelineState()
    var first = media.talkClip(from: 0, to: 4.5)
    first.transitionAfter = .crossFade
    first.transitionDuration = 0.5
    two.mainClips = [first, media.talkClip(from: 4.5, to: 9, at: 4.5)]
    var wiped = two
    wiped.mainClips[0].transitionAfter = .wipeLeft
    let kind = try diff(two, wiped, media: media).track("picture:main")
    checks.require(kind.map { !$0.changed.isEmpty || !$0.removed.isEmpty } == true,
                   "a dissolve changed to a wipe of the same length is a change of the picture")

    // An entrance and an exit stay at their clip's ends through a split: nothing changes.
    var animated = TimelineState()
    var clip = media.talkClip()
    clip.presetAnimation = ClipPresetAnimation(entrance: .rise, exit: .fade, intensity: 0.4)
    clip.videoFadeInDuration = 0.6
    clip.videoFadeOutDuration = 0.6
    animated.mainClips = [clip]
    var split = animated
    split.split(clipID: clip.id, at: 4.5)
    let splitDiff = try diff(animated, split, media: media)
    checks.require(splitDiff.tracks.allSatisfy { $0.spans.isEmpty && $0.unchanged.count == $0.before.count },
                   "a split of a clip with an entrance and an exit changes nothing")

    // The windows that render, not the stored lengths (Codex CXRCPT2 C): a split inside a 2 s exit leaves 0.5 s of it (picture
    // and sound alike) and is a change; a split outside it is none.
    var faded = TimelineState()
    var fading = media.talkClip()
    fading.videoFadeOutDuration = 2
    fading.presetAnimation.exit = .fade
    fading.fadeOutDuration = 2
    faded.mainClips = [fading]
    var inside = faded
    inside.split(clipID: fading.id, at: 8.5)
    let insideDiff = try diff(faded, inside, media: media)
    checks.require(insideDiff.track("picture:main")?.unchanged.isEmpty == true && insideDiff.track("sound:main")?.unchanged.isEmpty == true,
                   "a split inside a 2 s exit shortens what renders to 0.5 s: picture and sound changed, never unchanged")
    var outside = faded
    outside.split(clipID: fading.id, at: 4)
    checks.require(try diff(faded, outside, media: media).tracks.allSatisfy { $0.spans.isEmpty },
                   "a split outside the exit leaves what renders as it was: no change")

    // A 1 s black fade added between touching shots renders as two 0.5 s fades, its transition gone from the render copy
    // (Codex CXRCPT3 C: the person's clips have no fades, and it read "No changes"): picture and sound changed.
    var shots = TimelineState()
    shots.mainClips = [media.talkClip(from: 0, to: 4.5), media.talkClip(from: 5, to: 9, at: 4.5)]
    var dipped = shots
    dipped.mainClips[0].transitionAfter = .blackFade
    dipped.mainClips[0].transitionDuration = 1
    let dip = try diff(shots, dipped, media: media)
    checks.require(["picture:main", "sound:main"].allSatisfy { dip.track($0)?.spans.isEmpty == false && dip.track($0)?.unchanged.isEmpty == true },
                   "a black fade added between touching shots is a change of picture and sound, never unchanged "
                   + "(\(dip.tracks.map { "\($0.track): \($0.unchanged.count) unchanged" }))")

    var subtitled = TimelineState()
    subtitled.mainClips = [media.talkClip()]
    let line = SubtitleCue(start: 1, end: 2, text: "hello")
    let translated = SubtitleCue(start: 1, end: 2, text: "bonjour")
    var original = SubtitleDocumentModel(format: .srt)
    original.cues = [line]
    subtitled.subtitle = original
    var translation = SubtitleDocumentModel(format: .srt)
    translation.cues = [translated]
    subtitled.subtitleCompanion = SubtitleCompanion(translation: translation)
    var hidden = subtitled
    hidden.subtitleCompanion?.hiddenCueIDs = [line.id]
    checks.require(try diff(subtitled, hidden, media: media).items.contains { $0.item == "subtitle" && $0.kind == .changed },
                   "a cue hidden on its own is a change of that cue")
    var retranslated = subtitled
    retranslated.subtitleCompanion?.translation?.cues[0].text = "salut"
    checks.require(try diff(subtitled, retranslated, media: media).items.contains { $0.item == "translation" && $0.kind == .changed },
                   "a translated line rewritten is a change of the translation track")
    var look = subtitled
    look.subtitleHidden = true
    look.projectSubtitleStyle = BurnInStyle(name: "Project")
    let lookChanges = try diff(subtitled, look, media: media).output.map(\.what)
    checks.require(lookChanges.contains("subtitle_visible") && lookChanges.contains("subtitle_style"),
                   "hiding the subtitles and giving the project its own style are output changes (\(lookChanges))")

    // A style change past the first 200 characters of its canonical form (Codex CXRCPT2 D: outline 3 → 8 read unchanged).
    var styled = subtitled
    styled.projectSubtitleStyle = BurnInStyle(name: "Project", outlineWidth: 3)
    var outlined = styled
    outlined.projectSubtitleStyle?.outlineWidth = 8
    let outline = try diff(styled, outlined, media: media).output.first { $0.what == "subtitle_style" }
    checks.require(outline != nil && outline?.before != outline?.after && outline?.after.contains("8") == true,
                   "a style's outline 3 → 8 is an output change, told where it differs (\(String(describing: outline)))")

    // The order of two overlapping lines comes from their sources' lanes (cueMeta): swapping the sources reverses them.
    var stacked = TimelineState()
    let voice = EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 6, timelineStart: 0)
    stacked.mainClips = [media.talkClip()]
    stacked.audioTracks = [EditLane(clips: [voice])]
    let upper = SubtitleCue(start: 1, end: 3, text: "from the picture"), lower = SubtitleCue(start: 1, end: 3, text: "from the voice")
    var stackDocument = SubtitleDocumentModel(format: .srt)
    stackDocument.cues = [upper, lower]
    stacked.subtitle = stackDocument
    var meta = SubtitleCompanion(origin: .generated)
    meta.cueMeta[upper.id] = CueMeta(provenance: CueProvenance(clipID: stacked.mainClips[0].id))
    meta.cueMeta[lower.id] = CueMeta(provenance: CueProvenance(clipID: voice.id))
    stacked.subtitleCompanion = meta
    var swappedSources = stacked
    swappedSources.subtitleCompanion?.cueMeta[upper.id] = CueMeta(provenance: CueProvenance(clipID: voice.id))
    swappedSources.subtitleCompanion?.cueMeta[lower.id] = CueMeta(provenance: CueProvenance(clipID: stacked.mainClips[0].id))
    let reordered = try diff(stacked, swappedSources, media: media).items.filter { $0.item == "subtitle" && $0.kind == .changed }
    checks.require(reordered.count == 2, "two overlapping lines whose sources were swapped are drawn in the other order: both changed")

    var mastered = subtitled
    mastered.masterVolume = 1.0004
    let master = try diff(subtitled, mastered, media: media).output.first { $0.what == "master_volume" }
    checks.require(master != nil && master?.before != master?.after, "the master moved from 1 to 1.0004 shows, and reads different (\(String(describing: master)))")

    // Each sound's role, as the delivery checks name it: a picture's own sound is the camera's, a saved role wins.
    var scored = TimelineState()
    scored.mainClips = [media.talkClip()]
    var bed = EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 6, timelineStart: 0)
    bed.soundRole = .music
    scored.audioTracks = [EditLane(clips: [bed])]
    let soundPieces = EditSnapshotAdapter.soundTracks(scored, EditAssetKeys()).flatMap(\.pieces)
    let roles = soundPieces.map(\.role)
    checks.require(roles.contains("camera") && roles.contains("music"), "each sound carries its role: \(roles)")
    checks.require(soundPieces.contains { $0.mediaEnd.map { abs($0 - 9) < 0.05 } == true },
                   "and how long its media is, so nothing past the file is asked for (\(soundPieces.map(\.mediaEnd)))")

    var lanes = TimelineState()
    lanes.mainClips = [media.talkClip()]
    lanes.overlayTracks = [EditLane(clips: [media.talkClip(from: 0, to: 2)]), EditLane(clips: [media.talkClip(from: 2, to: 4)])]
    var swapped = lanes
    swapped.overlayTracks.reverse()
    let order = try diff(lanes, swapped, media: media).output.first { $0.what == "layer_order" }
    checks.require(order?.before.hasPrefix("V1,V2,V3") == true && order?.after.hasPrefix("V1,V3,V2") == true,
                   "two picture lanes swapped are a new layer order, told by the names they had (\(String(describing: order)))")
}
