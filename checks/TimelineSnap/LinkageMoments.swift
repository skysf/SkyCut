import Foundation
import SrtFlowCore

// Group 1n: what follows a code shot's moment (docs/plans/2026-12-18-code-shots.md, section 6; linkage rule 14), on plain states, in
// settle's order (magnet, the ties' bookkeeping whatever the switch, linkage): a re-render that moves a moment takes its tied items
// along, keeping their offsets; so do moving, speeding up and trimming the shot; a split at the moment re-points the tie to the right
// piece (half-open), a split of a narration re-points its right piece's lines, a split of a tied clip gives the tie to the piece with its
// anchor; with the switch off nothing follows (the bookkeeping still runs) and turning it on moves nothing; before 0:00 and voice over
// voice stay and say why, nothing trimmed; a hand edit off the moment unties, a volume edit doesn't, a deleted shot unties; V1's rules
// and a V1 drag leave tied items to their moment; a tied line moves whole with its translation; 2,000 items with 500 ties and 200 shots
// plan within a generous bound. Edges (review, 2026-12-19): a presenter speaking on V1 is a heard voice; a shot on V1 leads; a split
// before the moment reports nothing; a tie on V1 or in a link group goes whatever its age; a drag step over 400 generated lines with
// nothing cut stays cheap.

private let shotFile = URL(fileURLWithPath: "/tmp/srtflow-snap-check/motion-shot.mov")
private let voFile = URL(fileURLWithPath: "/tmp/srtflow-snap-check/voice.m4a")
private let fxFile = URL(fileURLWithPath: "/tmp/srtflow-snap-check/whoosh.wav")
private let v1File = URL(fileURLWithPath: "/tmp/srtflow-snap-check/v1.mp4")

/// A code shot of `seconds` with a 'land' moment at page second `land`.
private func shot(at start: Double, land: Double, seconds: Double = 4) -> EditClip {
    var clip = EditClip(sourceURL: shotFile, sourceDuration: seconds, timelineStart: start)
    var record = WebMotionClipRecord(page: "<p>", duration: seconds, fps: 24)
    record.provenance = WebMotionClipProvenance(fingerprint: String(repeating: "a", count: 64), renderer: 3, macOS: "26", webKit: "1",
                                                moments: [WebMotionClipMoment(name: "land", frame: Int(land * 24), time: land)])
    clip.webMotion = record
    return clip
}

/// Settles `change` on top of `before` in settle's order (TimelineSettlement.settle without the canvas reframe and colours).
private func settled(_ before: TimelineState, linkage: Bool = true, deletes: Bool = false,
                     _ change: (inout TimelineState) -> Void) -> (TimelineState, TimelineLinkage.Report) {
    var next = before
    change(&next)
    MainMagnet.settle(&next, after: before)
    TimelineMomentFollow.keepUp(&next, after: before)
    let basis = TimelineMomentFollow.aligningTies(before, with: next)
    let report = linkage ? TimelineLinkage.follow(from: basis, to: &next, deletesContent: deletes) : TimelineLinkage.Report()
    return (next, report)
}

private func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }

func checkLinkageMoments() {
    // V1: a picture [0, 20). V2: a shot at 2 s ('land' at page 1 s → 3 s). A1: a whoosh tied with its source second 0.5 on 'land'
    // (start 2.5), an untied effect at 3; a text tied with its 0.25 s on 'land' + 0.1 (start 2.85); an untied text over V1.
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 20)]
    let s = shot(at: 2, land: 1)
    state.overlayTracks = [EditLane(clips: [s])]
    var whoosh = EditClip(sourceURL: fxFile, isAudioOnly: true, sourceDuration: 1, timelineStart: 2.5)
    whoosh.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0.5, offset: 0)
    let loose = EditClip(sourceURL: fxFile, isAudioOnly: true, sourceDuration: 1, timelineStart: 5)
    state.audioTracks = [EditLane(clips: [whoosh, loose])]
    var title = TextOverlay(text: "LAND", timelineStart: 2.85, duration: 1, row: 0)
    title.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0.25, offset: 0.1)
    let plain = TextOverlay(text: "plain", timelineStart: 10, duration: 1, row: 1)
    state.textOverlays = [title, plain]

    // A re-render that moves 'land' to page 1.5 s: the whoosh and the title move +0.5, the untied effect stays.
    let (rerendered, report) = settled(state) { $0.update(s.id) { $0.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "land", frame: 36, time: 1.5)] } }
    check(near(rerendered.clip(with: whoosh.id)?.timelineStart, 3) && near(rerendered.textOverlays.first { $0.id == title.id }?.timelineStart, 3.35)
            && near(rerendered.clip(with: loose.id)?.timelineStart, 5),
          "a re-render that moves a moment takes what is tied to it along, keeping its offset; the untied effect stays")
    check(report.followed == [whoosh.id, title.id] && report.notFollowed.isEmpty, "…and the report says who followed")

    // Moving the shot, speeding it up, trimming its head: the tied items follow the moment's new time.
    let (moved, _) = settled(state) { $0.update(s.id) { $0.timelineStart = 3 } }
    check(near(moved.clip(with: whoosh.id)?.timelineStart, 3.5), "moving the shot by 1 s moves the tied whoosh by 1 s")
    let (faster, _) = settled(state) { $0.update(s.id) { $0.speed = 2 } }
    check(near(faster.clip(with: whoosh.id)?.timelineStart, 2), "at twice the speed 'land' is at 2.5 s: the whoosh follows (−0.5 s)")
    let (trimmed, _) = settled(state) { $0.update(s.id) { $0.sourceStart = 0.5; $0.sourceDuration = 3.5 } }
    check(near(trimmed.clip(with: whoosh.id)?.timelineStart, 2), "trimming 0.5 s off the shot's head moves 'land' 0.5 s earlier, and the whoosh")

    // A split exactly at the moment gives it to the right piece; the tie re-points to it, and moving that piece moves the whoosh.
    let (split, _) = settled(state) { $0.split(clipID: s.id, at: 3) }
    let right = split.overlayTracks.flatMap(\.clips).first { $0.id != s.id && $0.webMotion != nil }
    check(right != nil && split.clip(with: whoosh.id)?.momentTie?.shot == right?.id, "a split at the moment re-points the tie to the right piece")
    if let right {
        let (rightMoved, _) = settled(split) { $0.update(right.id) { $0.timelineStart += 1 } }
        check(near(rightMoved.clip(with: whoosh.id)?.timelineStart, 3.5), "…and moving the right piece moves what is tied to its moment")
    }

    // The switch off: nothing follows, the bookkeeping still runs; turned on again, nothing moves until a moment moves.
    let (off, offReport) = settled(state, linkage: false) { $0.update(s.id) { $0.timelineStart = 3 } }
    check(near(off.clip(with: whoosh.id)?.timelineStart, 2.5) && off.clip(with: whoosh.id)?.momentTie != nil && offReport.followed.isEmpty,
          "with Linkage off nothing follows, and the tie stays")
    let (splitOff, _) = settled(state, linkage: false) { $0.split(clipID: s.id, at: 3) }
    check(splitOff.clip(with: whoosh.id)?.momentTie?.shot != s.id, "…but the bookkeeping still runs: a split re-points the tie")
    let (on, _) = settled(off) { $0.update(loose.id) { $0.volume = 0.5 } }
    check(near(on.clip(with: whoosh.id)?.timelineStart, 2.5), "turning it back on moves nothing: the whoosh stays off its moment")

    // Before 0:00: 'land' moved from 1 s to 0 s of the page would put the whoosh at −0.5 s: it stays, says so, nothing trimmed.
    var atZero = state
    atZero.update(s.id) { $0.timelineStart = 0 }
    atZero.update(whoosh.id) { $0.timelineStart = 0.5; $0.momentTie?.offset = 0 }
    let (pulled, pulledReport) = settled(atZero) { $0.update(s.id) { $0.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "land", frame: 0, time: 0)] } }
    check(near(pulled.clip(with: whoosh.id)?.timelineStart, 0.5) && pulled.clip(with: whoosh.id)?.sourceStart == 0
            && pulledReport.notFollowed[whoosh.id] == "before_start",
          "a move before 0:00 isn't made: the whoosh stays whole and is reported (before_start)")

    // Voice over voice: a tied narration would land over another heard voice: it stays, voice_over_voice.
    var voices = state
    var narration = EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 2, timelineStart: 2)
    narration.soundRole = .voice
    narration.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 1, offset: 0)
    var other = EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 2, timelineStart: 5)
    other.soundRole = .voice
    voices.audioTracks.append(EditLane(clips: [narration, other]))
    let (crowded, crowdedReport) = settled(voices) { $0.update(s.id) { $0.timelineStart = 4 } }
    check(near(crowded.clip(with: narration.id)?.timelineStart, 2) && crowdedReport.notFollowed[narration.id] == "voice_over_voice",
          "a voice that would land over another heard voice stays (voice_over_voice)")

    // Upkeep: a hand edit off the moment unties, a volume edit keeps the tie, a deleted shot unties.
    let (handMoved, _) = settled(state) { $0.update(whoosh.id) { $0.timelineStart = 4 } }
    check(handMoved.clip(with: whoosh.id)?.momentTie == nil, "moving a tied item off its moment by hand unties it")
    let (louder, _) = settled(state) { $0.update(whoosh.id) { $0.volume = 0.3 } }
    check(louder.clip(with: whoosh.id)?.momentTie != nil, "a volume edit keeps the tie")
    let (together, _) = settled(state) { $0.update(s.id) { $0.timelineStart = 3 }; $0.update(whoosh.id) { $0.timelineStart = 3.5 } }
    check(together.clip(with: whoosh.id)?.momentTie != nil && near(together.clip(with: whoosh.id)?.timelineStart, 3.5),
          "moving the shot and its whoosh together keeps the tie and moves the whoosh once")
    let (noShot, _) = settled(state, deletes: true) { $0.remove(s.id) }
    check(noShot.clip(with: whoosh.id) != nil && noShot.clip(with: whoosh.id)?.momentTie == nil
            && noShot.textOverlays.first { $0.id == title.id }.map { $0.momentTie == nil } == true,
          "deleting the shot unties what followed it")

    // V1's rules leave tied items to their moment: delete 2 s of V1 under the shot with the magnet on.
    var rippled = state
    rippled.mainMagnet = true
    rippled.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 2), EditClip(sourceURL: v1File, sourceStart: 2, sourceDuration: 18, timelineStart: 2)]
    let (gone, _) = settled(rippled, deletes: true) { $0.mainClips.removeFirst() }
    let shotNow = gone.clip(with: s.id)
    check(near(shotNow?.timelineStart, 0) && near(gone.clip(with: whoosh.id)?.timelineStart, 0.5)
            && near(gone.textOverlays.first { $0.id == plain.id }?.timelineStart, 8),
          "a V1 ripple moves the shot (V1's rule), the tied whoosh with its moment (rule 14), the untied text with V1")
    // A tied whoosh over another V1 clip than its shot's: V1 ripples under the whoosh only, its moment stays, so it stays.
    var apart = state
    apart.mainMagnet = true
    apart.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 10), EditClip(sourceURL: v1File, sourceStart: 10, sourceDuration: 10, timelineStart: 10),
                       EditClip(sourceURL: v1File, sourceStart: 20, sourceDuration: 10, timelineStart: 20)]
    apart.update(whoosh.id) { $0.timelineStart = 25; $0.momentTie?.offset = 22 }
    let (closed, _) = settled(apart, deletes: true) { $0.mainClips.remove(at: 1) }
    check(near(closed.clip(with: whoosh.id)?.timelineStart, 25) && near(closed.clip(with: loose.id)?.timelineStart, 5),
          "V1's rules leave a tied item to its moment: a ripple under it alone doesn't move it")
    let carried = TimelineLinkage.attachments(of: Set(state.mainClips.map(\.id)), in: state)
    check(!carried.ids.contains(whoosh.id) && !carried.ids.contains(title.id) && carried.ids.contains(plain.id),
          "a V1 drag doesn't carry what is tied to a moment")

    checkLinkageMomentLines(state, shot: s)
    checkLinkageMomentEdges(state, shot: s)
    checkLinkageMomentReview(state, shot: s)
    checkLinkageMomentScale()
}

/// The review's edges: V1's voices and shots, a split before the moment, ties that can't stay, the drag path's cost.
private func checkLinkageMomentEdges(_ base: TimelineState, shot s: EditClip) {
    let voiced = MediaInfo(duration: 30, displaySize: .init(width: 160, height: 90), frameRate: 24, videoCodec: "h264", audioCodec: "aac",
                           hasAudio: true, audioCanCopyToMP4: true, fileBytes: 100, keyframeInterval: 0)
    // A presenter speaks on V1 [5, 10): a tied narration that would land at [6, 8) stays (voice_over_voice).
    var talk = base
    var presenter = EditClip(sourceURL: v1File, sourceStart: 5, sourceDuration: 5, timelineStart: 5, info: voiced)
    presenter.soundRole = .voice
    talk.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 5), presenter, EditClip(sourceURL: v1File, sourceStart: 10, sourceDuration: 10, timelineStart: 10)]
    var narration = EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 2, timelineStart: 2)
    narration.soundRole = .voice
    narration.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 1, offset: 0)
    talk.audioTracks.append(EditLane(clips: [narration]))
    let (spoken, spokenReport) = settled(talk) { $0.update(s.id) { $0.timelineStart = 6 } }
    check(near(spoken.clip(with: narration.id)?.timelineStart, 2) && spokenReport.notFollowed[narration.id] == "voice_over_voice",
          "a presenter speaking on V1 is a heard voice: a tied narration doesn't land over it (voice_over_voice)")

    // A shot on V1 leads: the magnet closes the gap before it, its tied whoosh follows its moment.
    var led = TimelineState()
    led.mainMagnet = true
    let lead = EditClip(sourceURL: v1File, sourceDuration: 4)
    let v1Shot = shot(at: 4, land: 1)
    led.mainClips = [lead, v1Shot]
    var whoosh = EditClip(sourceURL: fxFile, isAudioOnly: true, sourceDuration: 1, timelineStart: 4.5)
    whoosh.momentTie = MomentTie(shot: v1Shot.id, moment: "land", anchor: 0.5, offset: 0)
    led.audioTracks = [EditLane(clips: [whoosh])]
    let (closed, closedReport) = settled(led, deletes: true) { $0.mainClips.removeFirst() }
    check(near(closed.clip(with: v1Shot.id)?.timelineStart, 0) && near(closed.clip(with: whoosh.id)?.timelineStart, 0.5)
            && closedReport.followed == [whoosh.id],
          "a code shot on V1 leads: the magnet moves it 4 s earlier, and its tied whoosh with its moment")

    // A split before the moment: the right piece shows it where it was; nothing moves and nothing is reported.
    let tied = base.audioTracks[0].clips[0]
    let (split, splitReport) = settled(base) { $0.split(clipID: s.id, at: 2.5) }
    check(split.clip(with: tied.id)?.momentTie?.shot != s.id && near(split.clip(with: tied.id)?.timelineStart, 2.5)
            && splitReport.followed.isEmpty && splitReport.notFollowed.isEmpty,
          "a split before the moment re-points the tie, moves nothing and reports nothing (never moment_unknown)")

    // Ties that can't stay go whatever their age: a tied picture dragged onto V1; a new clip joined to its own sound.
    var lifted = base
    var pip = EditClip(sourceURL: v1File, sourceDuration: 2, timelineStart: 2.5)
    pip.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0.5, offset: 0)
    lifted.overlayTracks.append(EditLane(clips: [pip]))
    let (onV1, _) = settled(lifted) { state in
        state.overlayTracks[1].clips.removeAll()
        var moved = pip
        moved.timelineStart = 20
        state.mainClips.append(moved)
    }
    check(onV1.mainClips.last?.id == pip.id && onV1.mainClips.last?.momentTie == nil, "a tied picture dragged onto V1 is untied (V1 clips aren't tied)")
    var linked = pip
    linked.linkGroup = UUID()
    let (joined, _) = settled(base) { $0.overlayTracks.append(EditLane(clips: [linked])) }
    check(joined.clip(with: pip.id)?.linkGroup != nil && joined.clip(with: pip.id)?.momentTie == nil,
          "a new clip in a link group arrives untied (rule 13 keeps a picture with its own sound)")

    // The drag path: 100 clips under 400 generated lines, nothing tied or cut; 120 steps of a drag replayed from their snapshot, Linkage
    // off (the bookkeeping runs whatever the switch).
    var heavy = TimelineState()
    heavy.mainClips = (0..<50).map { EditClip(sourceURL: v1File, sourceStart: Double($0), sourceDuration: 1, timelineStart: Double($0)) }
    let voices = (0..<50).map { EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 1, timelineStart: Double($0)) }
    heavy.audioTracks = [EditLane(clips: voices)]
    var lines = SubtitleDocumentModel(format: .srt)
    var companion = SubtitleCompanion(origin: .generated)
    for index in 0..<400 {
        let cue = SubtitleCue(start: Double(index) / 8, end: Double(index) / 8 + 0.1, text: "w\(index)")
        lines.cues.append(cue)
        companion.cueMeta[cue.id] = CueMeta(provenance: CueProvenance(clipID: voices[index % 50].id, sourceStart: 0, sourceEnd: 0.1))
    }
    heavy.subtitle = lines
    heavy.subtitleCompanion = companion
    let started = Date()
    for step in 0..<120 {
        var next = heavy
        next.audioTracks[0].clips[49].timelineStart = 49 + Double(step) / 100
        // settleLive with the switch off: the magnet, the ties' bookkeeping, the aligned basis.
        MainMagnet.settle(&next, after: heavy)
        TimelineMomentFollow.keepUp(&next, after: heavy)
        _ = TimelineMomentFollow.aligningTies(heavy, with: next)
    }
    let seconds = Date().timeIntervalSince(started)
    // Debug build on an M1: 0.08 s; reading every line's clip each step (2026-12-19, before the review's fix): 3.6 s.
    check(seconds < 0.75, "120 drag steps over 400 generated lines, nothing cut or tied, Linkage off: " + String(format: "%.3f", seconds) + " s (bound 0.75 s)")
}

/// A tied standalone line moves whole with its translation; a split narration's right-half lines name the right piece.
private func checkLinkageMomentLines(_ base: TimelineState, shot s: EditClip) {
    var state = base
    let line = SubtitleCue(start: 3, end: 4, text: "boom"), translated = SubtitleCue(start: 3, end: 4, text: "boum")
    var original = SubtitleDocumentModel(format: .srt)
    original.cues = [line]
    state.subtitle = original
    var translation = SubtitleDocumentModel(format: .srt)
    translation.cues = [translated]
    var companion = SubtitleCompanion(translation: translation)
    companion.cueMeta[line.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0))
    companion.translationLinks[translated.id] = TranslationLink(sourceIDs: [line.id], sourceText: "boom")
    state.subtitleCompanion = companion
    let (moved, _) = settled(state) { $0.update(s.id) { $0.timelineStart = 3 } }
    check(near(moved.subtitleCues(of: .original).first?.start, 4) && near(moved.subtitleCues(of: .translation).first?.start, 4),
          "a tied line moves whole with its moment, and its translation with it")

    var voiced = base
    let voice = EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 8, timelineStart: 10)
    voiced.audioTracks.append(EditLane(clips: [voice]))
    let late = SubtitleCue(start: 15, end: 16, text: "late words")
    var document = SubtitleDocumentModel(format: .srt)
    document.cues = [late]
    voiced.subtitle = document
    var meta = SubtitleCompanion(origin: .generated)
    meta.cueMeta[late.id] = CueMeta(provenance: CueProvenance(clipID: voice.id, sourceStart: 5, sourceEnd: 6))
    voiced.subtitleCompanion = meta
    let (cut, _) = settled(voiced) { $0.split(clipID: voice.id, at: 13) }
    let rightPiece = cut.audioTracks.flatMap(\.clips).first { $0.sourceURL == voFile && $0.id != voice.id && near($0.timelineStart, 13) }
    check(rightPiece != nil && cut.subtitleCompanion?.cueMeta[late.id]?.provenance?.clipID == rightPiece?.id,
          "a split narration's right-half line names the right piece (rule 11 keeps its owner)")

    // The whoosh [2.5, 3.5) has its anchor (source 0.5) at 3 s: split exactly there, the right piece takes the tie; split after it,
    // the left piece keeps it.
    let whoosh = base.audioTracks[0].clips[0]
    for (at, side) in [(3.0, "right"), (3.25, "left")] {
        var split = base
        split.split(clipID: whoosh.id, at: at)
        let pieces = split.audioTracks.flatMap(\.clips).filter { $0.sourceURL == fxFile && $0.timelineStart < 4.5 }.sorted { $0.timelineStart < $1.timelineStart }
        let holder = pieces.firstIndex { $0.momentTie != nil }
        check(pieces.count == 2 && pieces.filter { $0.momentTie != nil }.count == 1 && holder == (side == "right" ? 1 : 0),
              "a tied clip split at \(at) s gives its one tie to the \(side) piece, the one that holds its anchor (half-open)")
    }
}

/// Codex CXSHOTS4: narration SkyCut made counts as a voice without a role or lines (C7); a translation that starts before its line keeps
/// both where they are rather than be trimmed at 0:00, and a translation of two tied lines moves with them (C8); a shot replaced by an
/// ordinary file takes its ties with it (C9).
private func checkLinkageMomentReview(_ base: TimelineState, shot s: EditClip) {
    // C7: generated narration [4.5, 6.5) in SkyCut's voice-over folder, no role, no lines; a tied voice moving onto it stays.
    TimelineMomentFollow.inferredVoice = { $0.sourceURL.deletingLastPathComponent().lastPathComponent == "Voiceovers" }
    defer { TimelineMomentFollow.inferredVoice = nil }
    var talk = base
    let made = EditClip(sourceURL: URL(fileURLWithPath: "/tmp/srtflow-snap-check/Voiceovers/line.wav"), isAudioOnly: true,
                        sourceDuration: 2, timelineStart: 4.5)
    var tied = EditClip(sourceURL: voFile, isAudioOnly: true, sourceDuration: 1, timelineStart: 2.5)
    tied.soundRole = .voice
    tied.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0.5, offset: 0)
    talk.audioTracks.append(EditLane(clips: [made, tied]))
    let (crowded, report) = settled(talk) { $0.update(s.id) { $0.timelineStart = 4 } }
    check(near(crowded.clip(with: tied.id)?.timelineStart, 2.5) && report.notFollowed[tied.id] == "voice_over_voice",
          "narration SkyCut made counts as a heard voice without a role or lines: a tied voice doesn't land on it")

    // C8: a tied line [0.5, 1.5) whose translation starts at 0.3; 'land' moves 0.4 s earlier: the translation would cross 0:00.
    var lines = base
    let line = SubtitleCue(start: 0.5, end: 1.5, text: "boom"), early = SubtitleCue(start: 0.3, end: 1.5, text: "boum")
    var original = SubtitleDocumentModel(format: .srt), translation = SubtitleDocumentModel(format: .srt)
    (original.cues, translation.cues) = ([line], [early])
    lines.subtitle = original
    var companion = SubtitleCompanion(translation: translation)
    companion.cueMeta[line.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: -2.5))
    companion.translationLinks[early.id] = TranslationLink(sourceIDs: [line.id], sourceText: "boom")
    lines.subtitleCompanion = companion
    let (kept, keptReport) = settled(lines) { $0.update(s.id) { $0.timelineStart = 1.6 } }
    check(near(kept.subtitleCues(of: .original).first?.start, 0.5) && near(kept.subtitleCues(of: .translation).first?.start, 0.3)
            && near(kept.subtitleCues(of: .translation).first?.end, 1.5) && keptReport.notFollowed[line.id] == "before_start",
          "a line whose translation would cross 0:00 stays with it, nothing trimmed (before_start)")
    // Two tied lines on one moment, one translation made from both: it moves with them.
    let second = SubtitleCue(start: 4, end: 5, text: "bang"), both = SubtitleCue(start: 3, end: 5, text: "boum bang")
    var pair = base
    var two = SubtitleDocumentModel(format: .srt), joined = SubtitleDocumentModel(format: .srt)
    (two.cues, joined.cues) = ([SubtitleCue(id: line.id, start: 3, end: 4, text: "boom"), second], [both])
    pair.subtitle = two
    var meta = SubtitleCompanion(translation: joined)
    meta.cueMeta[line.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0))
    meta.cueMeta[second.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 1))
    meta.translationLinks[both.id] = TranslationLink(sourceIDs: [line.id, second.id], sourceText: "boom bang")
    pair.subtitleCompanion = meta
    let (moved, _) = settled(pair) { $0.update(s.id) { $0.timelineStart = 3 } }
    check(near(moved.subtitleCues(of: .translation).first?.start, 4) && near(moved.subtitleCues(of: .original).last?.start, 5),
          "a translation made from two lines tied to one moment moves with them")

    // C9: the shot replaced by an ordinary file (its id kept, its web motion gone): its ties go.
    let whoosh = base.audioTracks[0].clips[0]
    let (replaced, _) = settled(base) { $0.update(s.id) { $0.webMotion = nil } }
    check(replaced.clip(with: whoosh.id) != nil && replaced.clip(with: whoosh.id)?.momentTie == nil, "a shot replaced by an ordinary file takes its ties with it")
    checkSharedTranslations()
}

/// Codex CXSHOTS6 R5: a translation made from two tied lines is theirs even when they follow different moments: deleting the picture under
/// them never deletes it while they stay, and it moves with them when their moments move by one shift; made from a tied line and an untied
/// one, it is kept too, and reported as kept.
private func checkSharedTranslations() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 10), EditClip(sourceURL: v1File, sourceStart: 10, sourceDuration: 10, timelineStart: 10)]
    // The shot sits over the second picture: 'land' at 13 s, 'ring' at 14 s; the lines, 10 s before them, over the first picture.
    var s = shot(at: 12, land: 1)
    s.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "land", frame: 24, time: 1), WebMotionClipMoment(name: "ring", frame: 48, time: 2)]
    state.overlayTracks = [EditLane(clips: [s])]
    let a = SubtitleCue(start: 3, end: 4, text: "boom"), b = SubtitleCue(start: 4, end: 5, text: "bang"), both = SubtitleCue(start: 3, end: 5, text: "boum bang")
    var original = SubtitleDocumentModel(format: .srt), translation = SubtitleDocumentModel(format: .srt)
    (original.cues, translation.cues) = ([a, b], [both])
    state.subtitle = original
    var companion = SubtitleCompanion(translation: translation)
    companion.cueMeta[a.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: -10))
    companion.cueMeta[b.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "ring", anchor: 0, offset: -10))
    companion.translationLinks[both.id] = TranslationLink(sourceIDs: [a.id, b.id], sourceText: "boom bang")
    state.subtitleCompanion = companion
    let (gone, _) = settled(state, deletes: true) { $0.mainClips.removeFirst() }
    check(gone.subtitleCues(of: .original).count == 2 && gone.subtitleCues(of: .translation).map(\.id) == [both.id],
          "deleting the picture under two lines tied to different moments never deletes their shared translation")
    let (moved, _) = settled(state) { $0.update(s.id) { $0.timelineStart = 13 } }
    check(near(moved.subtitleCues(of: .translation).first?.start, 4) && near(moved.subtitleCues(of: .translation).first?.end, 6),
          "…and it moves with them when both moments move by one shift")
    var half = state
    half.subtitleCompanion?.cueMeta[b.id]?.tie = nil
    let (kept, report) = settled(half, deletes: true) { $0.mainClips.removeFirst() }
    check(kept.subtitleCues(of: .original).map(\.id) == [a.id] && kept.subtitleCues(of: .translation).map(\.id) == [both.id] && report.keptCues == [both.id] && report.leftCues.isEmpty,
          "made from a tied line and an untied one, it stays (reported as kept) while its tied line does")
    // V1 trimmed or sped up under it (Codex CXSHOTS7 B4): exactly half of what it says is left, so it isn't deleted; cutting it would take
    // the tied line's seconds from it. The untied line is still V1's; moved whole with the picture, the translation goes along.
    var mixed = state
    mixed.subtitleCompanion?.cueMeta[a.id]?.tie = nil
    for (what, change) in [("trimmed", { $0.sourceDuration = 4 }), ("sped up", { $0.speed = 2 })] as [(String, (inout EditClip) -> Void)] {
        let (cut, cutReport) = settled(mixed) { change(&$0.mainClips[0]) }
        let there = cut.subtitleCues(of: .translation).first
        check(cut.subtitleCues(of: .original).count == 2 && near(there?.start, 3) && near(there?.end, 5) && cutReport.keptCues == [both.id] && cutReport.leftCues.isEmpty,
              "V1 \(what) under a translation with a tied line: it keeps its seconds and is reported: \(String(describing: there?.start)) \(String(describing: there?.end))")
    }
    let (along, _) = settled(mixed) { for index in $0.mainClips.indices { $0.mainClips[index].timelineStart += 1 } }
    check(near(along.subtitleCues(of: .translation).first?.start, 4) && near(along.subtitleCues(of: .translation).first?.end, 6),
          "…while V1 moved whole still takes it along, whole")
}

/// 2,000 items, 500 tied, 200 shots: one settle of a change that moves every moment, the median of three. This unoptimised build takes
/// 0.32 s on an M1 and 0.39, 0.56 and 0.6 s on three of GitHub's runners (2026-12-19), SkyCut as shipped 0.02 s. The bound leaves room for a
/// slow runner: twice the work is red on the two slower ones, three times on all three.
private func checkLinkageMomentScale() {
    var state = TimelineState()
    state.mainClips = [EditClip(sourceURL: v1File, sourceDuration: 3_000)]
    let shots = (0..<200).map { shot(at: Double($0) * 10, land: 1) }
    state.overlayTracks = [EditLane(clips: shots)]
    var texts: [TextOverlay] = []
    for index in 0..<1_800 {
        var text = TextOverlay(text: "t\(index)", timelineStart: Double(index), duration: 0.5, row: index % 4)
        if index < 500 { text.momentTie = MomentTie(shot: shots[index % 200].id, moment: "land", anchor: 0, offset: 0.2) }
        texts.append(text)
    }
    state.textOverlays = texts
    let runs = (0..<3).map { _ in
        let started = Date()
        let (_, report) = settled(state) { state in
            for shot in shots { state.update(shot.id) { $0.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "land", frame: 48, time: 2)] } }
        }
        return (seconds: Date().timeIntervalSince(started), told: report.followed.count + report.notFollowed.count)
    }
    let seconds = runs.map(\.seconds).sorted()[1]
    print("  1n: rule 14 over 2,000 items, 500 ties, 200 shots: " + runs.map { String(format: "%.3f", $0.seconds) }.joined(separator: ", ") + " s")
    check(runs.allSatisfy { $0.told == 500 } && seconds < 1,
          "2,000 items, 500 ties, 200 shots: rule 14 plans and lands in " + String(format: "%.3f", seconds) + " s (the median of three, bound 1 s)")
}
