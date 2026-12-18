import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - The edit receipt's snapshot, built from a timeline (docs/plans/2026-12-17-edit-receipt.md sections 4.1, 6)
//
// What it covers: one TimelineState as the plain values of SrtFlowShared's `EditSnapshot`. The output properties; picture
// tracks from the render copy (`expandingTransitionHandles`, the same expansion both render pipelines use), hidden pieces
// included and marked; sound tracks from the audio engine's own list of what plays (`AudioEngineConfig.make` fed the raw
// state: it expands transition handles itself), each piece with its effective level (master × track × clip at its loudest);
// both subtitle tracks (each cue with its hiding and settings), the subtitles' look as whole-film properties, texts, shapes
// and filters. Media identity is the content hash (`EditAssetKeys`): an upscaled clip is its original file plus
// `upscale.sourceOffset`, a still its PNG, a web-motion clip its page; the movie path never counts. A picture's edges carry
// the transition's kind and the entrance or exit animation; a sound's, its fades. Each pipeline's seam rule goes with its
// tracks: the export's `>` for V1's picture, the engine's `<` for V1's sound. Code shots, ties and heard voices:
// EditSnapshotShotsAdapter. Which stored field is compared where: EditSnapshotFields.
// What it doesn't: comparing (SrtFlowShared), which file is which (EditAssetKeys, EditContentHashes), what counts as a setting
// (EditSnapshotSettings).

enum EditSnapshotAdapter {
    /// `provenance`: where the sounds came from (`AIListenVoiceCheck.provenance()`, read on the main actor), for each sound's
    /// role: a clip's saved role first, as the delivery checks name it. `linkage`: the Linkage switch frozen with this side (nil:
    /// not known), for why a tied item didn't follow its code shot's moment.
    static func snapshot(of state: TimelineState, keys: EditAssetKeys,
                         provenance: AIListenVoicePlan.Provenance = AIListenVoicePlan.Provenance(), linkage: Bool? = nil) -> EditSnapshot {
        var snapshot = EditSnapshot(output: output(state), tracks: pictureTracks(state, keys) + soundTracks(state, keys, provenance: provenance),
                                    subtitles: subtitles(state), items: items(state))
        EditSnapshotShotsAdapter.fill(&snapshot, from: state, keys: keys, linkage: linkage)
        return snapshot
    }

    /// What a clip's sound is, as the delivery checks name it (its saved role, else where it came from).
    static func role(of clip: EditClip, provenance: AIListenVoicePlan.Provenance) -> String {
        (clip.soundRole.map(DeliverySoundRole.init) ?? DeliverySoundRole(provenance.kind(of: clip))).rawValue
    }

    /// Both subtitle tracks' cues, each with its hiding, its other settings and its place among the lines drawn with it.
    static func subtitles(_ state: TimelineState) -> [SnapshotCue] {
        let hidden = state.subtitleCompanion?.hiddenCueIDs ?? []
        func cues(_ document: SubtitleDocumentModel?, _ track: SnapshotCue.Track, _ order: SubtitleTrack) -> [SnapshotCue] {
            let stacks = stacking(state.orderedSubtitleCues(of: order))
            return (document?.cues ?? []).map { cue in
                SnapshotCue(id: cue.id.uuidString, start: cue.start, end: cue.end, text: cue.text, track: track,
                            hidden: hidden.contains(cue.id), settings: EditSnapshotSettings.cue(cue), stack: stacks[cue.id] ?? 0)
            }
        }
        return cues(state.subtitle, .original, .original) + cues(state.subtitleCompanion?.translation, .translation, .translation)
    }

    /// For each line, how many lines drawn before it (in the App's stacking order: start, then the lane its source sits on,
    /// cueMeta's provenance) are on screen at the same time. A provenance swap that reverses two overlapping lines shows.
    static func stacking(_ ordered: [SubtitleCue]) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        var showing: [SubtitleCue] = []
        for cue in ordered {
            showing.removeAll { $0.end <= cue.start }
            result[cue.id] = showing.filter { $0.start < cue.end }.count
            showing.append(cue)
        }
        return result
    }

    static func output(_ state: TimelineState) -> SnapshotOutput {
        var lanes = [SnapshotLane(lane: "main", name: "V1", fader: state.mainVolume, hidden: state.mainHidden)]
        for (index, lane) in state.overlayTracks.enumerated() {
            lanes.append(SnapshotLane(lane: lane.id.uuidString, name: "V\(index + 2)", fader: lane.volume, hidden: lane.isHidden))
        }
        for (index, lane) in state.audioTracks.enumerated() {
            lanes.append(SnapshotLane(lane: lane.id.uuidString, name: "A\(index + 1)", fader: lane.volume, hidden: lane.isHidden))
        }
        return SnapshotOutput(canvas: state.canvasRatio.rawValue, frameRate: Double(state.frameRate.fps), length: state.duration,
                              ending: state.minimumDuration, masterVolume: state.masterVolume, lanes: lanes,
                              properties: properties(state))
    }

    /// How the subtitles are drawn on the whole film: each track's visibility, layout and styles, the project's style and
    /// the word highlight.
    static func properties(_ state: TimelineState) -> [String: String] {
        [
            "subtitle_visible": String(!state.subtitleHidden),
            "translation_visible": String(!state.translationHidden),
            "subtitle_layout": EditSnapshotSettings.property(state.subtitleLayout),
            "translation_layout": EditSnapshotSettings.property(state.translationLayout),
            "subtitle_style": EditSnapshotSettings.property(state.projectSubtitleStyle),
            "subtitle_highlight": EditSnapshotSettings.property(state.subtitleHighlight),
            "subtitle_styles": EditSnapshotSettings.property(state.subtitle?.styles),
            "translation_styles": EditSnapshotSettings.property(state.subtitleCompanion?.translation?.styles)
        ]
    }

    // MARK: Picture

    static func pictureTracks(_ state: TimelineState, _ keys: EditAssetKeys) -> [SnapshotTrack] {
        var copy = state
        copy.sortMainClipsByStart()
        copy = copy.expandingTransitionHandles()
        let own = Dictionary(state.allClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let main = copy.mainClips.enumerated().map { index, clip in
            picture(clip, own: own[clip.id], keys: keys, hidden: state.mainHidden,
                    before: index > 0 ? transition(in: copy, after: index - 1) : (0, ""),
                    after: transition(in: copy, after: index))
        }
        var tracks = [SnapshotTrack(kind: .picture, lane: "main", name: "V1",
                                    seam: SeamRule(tolerance: TimelineState.mainGapTolerance, inclusive: true), pieces: main)]
        for (index, lane) in copy.overlayTracks.enumerated() {
            let pieces = lane.clips.map { picture($0, own: own[$0.id], keys: keys, hidden: lane.isHidden, before: (0, ""), after: (0, "")) }
            tracks.append(SnapshotTrack(kind: .picture, lane: lane.id.uuidString, name: "V\(index + 2)", pieces: pieces))
        }
        return tracks
    }

    /// The transition between V1's clip `index` and the next in the render copy: its overlap and its kind ("" without one).
    private static func transition(in copy: TimelineState, after index: Int) -> (overlap: Double, kind: String) {
        let overlap = copy.transitionOverlap(afterMainIndex: index)
        return (overlap, overlap > 0 ? copy.mainClips[index].transitionAfter.rawValue : "")
    }

    /// An entrance or exit animation as an edge's effect: its kind and intensity, "" without one or without time to play.
    private static func effect(_ kind: ClipPresetKind, _ animation: ClipPresetAnimation, window: Double) -> String {
        kind == .none || window <= 0 ? "" : "\(kind.rawValue)@\(animation.intensity)"
    }

    /// The fade or animation window an edge really gets, as both pipelines render it (Codex CXRCPT2 C): the render copy's
    /// lengths clamped to its piece (`FadeWindow.clamped`), and none where a transition owns the edge. A split inside a 2 s
    /// exit leaves 0.5 s of it: the stored 2 s would read unchanged; a black fade between touching shots is two fades in the
    /// render copy, its transition gone: the person's clips have none (Codex CXRCPT3 C).
    static func windows(fadeIn: Double, fadeOut: Double, span: Double, transitionIn: Double, transitionOut: Double) -> FadeWindow {
        FadeWindow.clamped(fadeIn: fadeIn, fadeOut: fadeOut, span: span).suppressing(fadeIn: transitionIn > 0, fadeOut: transitionOut > 0)
    }

    private static func picture(_ clip: EditClip, own: EditClip?, keys: EditAssetKeys, hidden: Bool,
                                before: (overlap: Double, kind: String), after: (overlap: Double, kind: String)) -> SnapshotPiece {
        let key = keys.key(for: clip)
        let window = windows(fadeIn: clip.videoFadeInDuration, fadeOut: clip.videoFadeOutDuration, span: clip.timelineDuration,
                             transitionIn: before.overlap, transitionOut: after.overlap)
        return SnapshotPiece(
            id: clip.id.uuidString, asset: key.asset, assetProven: key.proven, file: key.file, start: clip.timelineStart,
            end: clip.timelineEnd, sourceStart: clip.sourceStart + key.offset, speed: clip.speed,
            settings: EditSnapshotSettings.clip(clip, picture: true),
            head: SnapshotEdge(fade: window.fadeIn, transition: before.overlap, kind: before.kind,
                               effect: effect(clip.presetAnimation.entrance, clip.presetAnimation, window: window.fadeIn)),
            tail: SnapshotEdge(fade: window.fadeOut, transition: after.overlap, kind: after.kind,
                               effect: effect(clip.presetAnimation.exit, clip.presetAnimation, window: window.fadeOut)),
            link: clip.linkGroup?.uuidString, level: hidden || clip.isHidden ? 0 : 1, isAudioOnly: clip.isAudioOnly,
            frameRate: clip.webMotion.map { Double($0.fps) } ?? (clip.isStillImage ? nil : clip.info?.frameRate),
            ownSource: own.map { ownWindow($0, offset: key.offset) }
        )
    }

    // MARK: Sound

    static func soundTracks(_ state: TimelineState, _ keys: EditAssetKeys,
                            provenance: AIListenVoicePlan.Provenance = AIListenVoicePlan.Provenance()) -> [SnapshotTrack] {
        let config = AudioEngineConfig.make(from: state, measuringSceneCompensation: false)
        var copy = state
        copy.sortMainClipsByStart()
        copy = copy.expandingTransitionHandles()
        let mainIndex = Dictionary(copy.mainClips.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let own = Dictionary(state.allClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rendered = Dictionary(copy.allClips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(state.overlayTracks.enumerated().map { ($0.element.id, "V\($0.offset + 2)") }
            + state.audioTracks.enumerated().map { ($0.element.id, "A\($0.offset + 1)") }, uniquingKeysWith: { first, _ in first })
        return config.tracks.compactMap { track -> SnapshotTrack? in
            let lane: String, name: String, isMain: Bool
            switch track.meterKey {
            case .track(.main): (lane, name, isMain) = ("main", "V1", true)
            case .track(.lane(let id)): (lane, name, isMain) = (id.uuidString, names[id] ?? track.name, false)
            case .master: return nil
            }
            let pieces = track.segments.compactMap { segment -> SnapshotPiece? in
                guard let clip = own[segment.clipID] else { return nil }
                let key = keys.key(for: clip)
                let index = isMain ? mainIndex[clip.id] : nil
                let loudest = segment.gain.points.flatMap { [$0.from, $0.to] }.max() ?? 1
                let transitionIn = index.map { $0 > 0 ? copy.transitionOverlap(afterMainIndex: $0 - 1) : 0 } ?? 0
                let transitionOut = index.map { copy.transitionOverlap(afterMainIndex: $0) } ?? 0
                let shape = rendered[clip.id] ?? clip   // the render copy's piece: its fades (a black fade's halves), its span
                let window = windows(fadeIn: shape.fadeInDuration, fadeOut: shape.fadeOutDuration, span: shape.timelineDuration,
                                     transitionIn: transitionIn, transitionOut: transitionOut)
                return SnapshotPiece(
                    id: clip.id.uuidString, asset: key.asset, assetProven: key.proven, file: key.file, start: segment.start,
                    end: segment.end, sourceStart: segment.sourceStart + key.offset, speed: segment.speed,
                    settings: EditSnapshotSettings.clip(clip, picture: false),
                    head: SnapshotEdge(fade: window.fadeIn, transition: transitionIn),
                    tail: SnapshotEdge(fade: window.fadeOut, transition: transitionOut),
                    link: clip.linkGroup?.uuidString, level: Double(config.master) * Double(track.fader) * Double(loudest),
                    isAudioOnly: clip.isAudioOnly, ownSource: ownWindow(clip, offset: key.offset),
                    role: role(of: clip, provenance: provenance),
                    mediaEnd: clip.upscale.map { $0.originalInfo?.duration } ?? (clip.info?.duration ?? clip.audioAssetDuration)
                )
            }
            let seam = isMain ? SeamRule(tolerance: TimelineState.mainGapTolerance, inclusive: false) : .touching
            return SnapshotTrack(kind: .sound, lane: lane, name: name, seam: seam, pieces: pieces)
        }
    }

    /// The clip's own source window as the person set it, in its media identity's seconds.
    private static func ownWindow(_ clip: EditClip, offset: Double) -> SourceSpan {
        SourceSpan(start: clip.sourceStart + offset, end: clip.sourceStart + clip.sourceDuration + offset)
    }

    // MARK: Items

    static func items(_ state: TimelineState) -> [SnapshotItem] {
        state.textOverlays.map {
            SnapshotItem(kind: .text, id: $0.id.uuidString, start: $0.timelineStart, end: $0.timelineEnd, settings: EditSnapshotSettings.text($0))
        } + state.shapes.map {
            SnapshotItem(kind: .shape, id: $0.id.uuidString, start: $0.timelineStart, end: $0.timelineEnd, settings: EditSnapshotSettings.shape($0))
        } + state.filters.map {
            SnapshotItem(kind: .filter, id: $0.id.uuidString, start: $0.timelineStart, end: $0.timelineEnd, settings: EditSnapshotSettings.filter($0))
        }
    }
}
