import Foundation
import SrtFlowCore

// Group 1m: an edit that cuts a clip into pieces keeps what sat on it by explicit lineage (`TimelineLineage`: each new piece
// knows the clip it was cut from), B138 and Codex CXRCPT2 B and L:
// - a head cut (cut_speech keep: the original id is gone, the rest is a new piece) keeps a narration line and its translation;
// - two overlapping playbacks of one recording split at the same second keep each line on its own playback's piece;
// - a cut in the middle keeps the line on the remainder, moved with it;
// - on V1, a text over the second of two playbacks of one file stays put when both are split;
// - with 2,000 clips and one linked line, a live update stays cheap (no lookup per clip per clip).

private let take = URL(fileURLWithPath: "/tmp/srtflow-snap-check/narration-take.m4a")
private let shot = URL(fileURLWithPath: "/tmp/srtflow-snap-check/repeated-shot.mp4")

private func span(_ state: TimelineState, _ id: UUID) -> [Double]? {
    state.subtitleCue(id).map { [($0.start * 1000).rounded() / 1000, ($0.end * 1000).rounded() / 1000] }
}

/// Lines generated from `clip` (provenance), and one translation of the first.
private func voiced(_ state: inout TimelineState, lines: [(SubtitleCue, UUID)], translation: SubtitleCue? = nil) {
    var original = SubtitleDocumentModel(format: .srt)
    original.cues = lines.map(\.0)
    state.subtitle = original
    var companion = SubtitleCompanion(origin: .generated)
    for (cue, clip) in lines { companion.cueMeta[cue.id] = CueMeta(provenance: CueProvenance(clipID: clip)) }
    if let translation, let first = lines.first?.0 {
        var translated = SubtitleDocumentModel(format: .srt)
        translated.cues = [translation]
        companion.translation = translated
        companion.translationLinks[translation.id] = TranslationLink(sourceIDs: [first.id], sourceText: first.text)
    }
    state.subtitleCompanion = companion
}

func checkLinkageLineage() {
    checkHeadCut()
    checkOverlappingPlaybacks()
    checkMiddleCut()
    checkRepeatedShots()
    checkLineageScale()
}

/// cut_speech keep on a narration's head: split where the kept part begins, delete the head (the original id).
private func checkHeadCut() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: shot, sourceDuration: 20, timelineStart: 0)]
    let narration = EditClip(sourceURL: take, isAudioOnly: true, sourceDuration: 10, timelineStart: 2)
    state.audioTracks = [EditLane(clips: [narration])]
    let line = SubtitleCue(start: 5, end: 6, text: "kept after the intro")
    let translated = SubtitleCue(start: 5, end: 6, text: "gardé après l'intro")
    voiced(&state, lines: [(line, narration.id)], translation: translated)
    var cut = state
    LinkRegrouping.split([narration.id], at: 3, in: &cut)
    cut.remove(narration.id)
    TimelineLinkage.follow(from: state, to: &cut, deletesContent: true)
    checkEqual(span(cut, line.id), [5, 6], "1m: a head cut keeps the line whose speech is on the rest (the original id is gone)")
    checkEqual(span(cut, translated.id), [5, 6], "1m: and its translation")
}

/// Two playbacks of one recording overlapping on A1 and A2, both split at 5 s.
private func checkOverlappingPlaybacks() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: shot, sourceDuration: 20, timelineStart: 0)]
    let first = EditClip(sourceURL: take, isAudioOnly: true, sourceDuration: 10, timelineStart: 0)
    let second = EditClip(sourceURL: take, isAudioOnly: true, sourceDuration: 10, timelineStart: 2)
    state.audioTracks = [EditLane(clips: [first]), EditLane(clips: [second])]
    let a = SubtitleCue(start: 8, end: 9, text: "said by the first playback")
    let b = SubtitleCue(start: 8, end: 9, text: "said by the second playback")
    voiced(&state, lines: [(a, first.id), (b, second.id)])
    var split = state
    LinkRegrouping.split([first.id, second.id], at: 5, in: &split)
    TimelineLinkage.follow(from: state, to: &split, deletesContent: false)
    checkEqual(span(split, a.id), [8, 9], "1m: a line stays on its own playback's piece")
    checkEqual(span(split, b.id), [8, 9], "1m: the other playback's piece of the same recording never takes it")
}

/// cut_speech remove 3–5 s of a narration: split at 5 and 3, delete the middle, close the gap behind it.
private func checkMiddleCut() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: shot, sourceDuration: 20, timelineStart: 0)]
    let narration = EditClip(sourceURL: take, isAudioOnly: true, sourceDuration: 10, timelineStart: 0)
    state.audioTracks = [EditLane(clips: [narration])]
    let line = SubtitleCue(start: 7, end: 8, text: "after the cut")
    voiced(&state, lines: [(line, narration.id)])
    var cut = state
    LinkRegrouping.split([narration.id], at: 5, in: &cut)
    let middle = LinkRegrouping.split([narration.id], at: 3, in: &cut)   // the pieces right of 3 s: the middle
    if let removed = middle.first { cut.remove(removed) }
    if let rest = cut.audioTracks[0].clips.first(where: { $0.sourceStart >= 5 - 1e-6 }) {
        cut.update(rest.id) { $0.timelineStart = 3 }
    }
    TimelineLinkage.follow(from: state, to: &cut, deletesContent: true)
    checkEqual(span(cut, line.id), [5, 6], "1m: a line on the remainder of a cut in the middle moves with it")
}

/// V1: the same file twice (0–10 s and 10–20 s); a text over the second's 5th second. Both split at their 5th second.
private func checkRepeatedShots() {
    var state = TimelineState()
    let firstShot = EditClip(sourceURL: shot, sourceDuration: 10, timelineStart: 0)
    let secondShot = EditClip(sourceURL: shot, sourceDuration: 10, timelineStart: 10)
    state.mainClips = [firstShot, secondShot]
    let title = TextOverlay(text: "On the second shot", timelineStart: 15.2, duration: 0.5, row: 0)
    state.textOverlays = [title]
    var split = state
    split.split(clipID: firstShot.id, at: 5)
    split.split(clipID: secondShot.id, at: 15)
    TimelineLinkage.follow(from: state, to: &split, deletesContent: false)
    checkEqual(split.textOverlays.first?.timelineStart, 15.2, "1m: a text over one playback never follows another playback's piece")
}

/// 2,000 clips on A1 and one linked line; one clip moves. The rule looks each clip up once.
private func checkLineageScale() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: shot, sourceDuration: 3_000, timelineStart: 0)]
    let clips = (0..<2_000).map { EditClip(sourceURL: take, isAudioOnly: true, sourceStart: Double($0), sourceDuration: 1,
                                            timelineStart: Double($0)) }
    state.audioTracks = [EditLane(clips: clips)]
    let line = SubtitleCue(start: 1_000.2, end: 1_000.8, text: "one line")
    voiced(&state, lines: [(line, clips[1_000].id)])
    var moved = state
    moved.update(clips[1_000].id) { $0.timelineStart = 2_500 }
    let started = Date()
    TimelineLinkage.follow(from: state, to: &moved, deletesContent: false)
    let seconds = Date().timeIntervalSince(started)
    checkEqual(span(moved, line.id), [2_500.2, 2_500.8], "1m: the line follows its clip")
    print("  1m: one live update over 2,000 clips took \(String(format: "%.4f", seconds)) s")
    check(seconds < 0.15, "1m: one live update over 2,000 clips stays cheap (\(String(format: "%.3f", seconds)) s, budget 0.15 s)")
}
