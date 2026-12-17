import CryptoKit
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
// tracks: the export's `>` for V1's picture, the engine's `<` for V1's sound. Which stored field is compared where:
// EditSnapshotFields.
// What it doesn't: comparing (SrtFlowShared), hashing (EditContentHashes), what counts as a setting (EditSnapshotSettings).

/// The media identities of a timeline's clips, resolved off the main thread before a snapshot is built.
struct EditAssetKeys: Sendable {
    /// Standardized path → content hash.
    var hashes: [String: String] = [:]

    struct Key: Equatable {
        var asset: String
        var proven: Bool
        /// Added to the clip's source times: an upscaled clip's are its original's.
        var offset: Double
        var file: String
    }

    /// The media a clip's identity is read from, and its offset.
    static func media(of clip: EditClip) -> (url: URL, offset: Double)? {
        if clip.webMotion != nil { return nil }
        if let upscale = clip.upscale { return (upscale.originalURL, upscale.sourceOffset) }
        return (clip.stillImageURL ?? clip.sourceURL, 0)
    }

    func key(for clip: EditClip) -> Key {
        if let record = clip.webMotion {
            let page = EditSnapshotSettings.canonical(record, dropping: ["provenance"])
            let digest = SHA256.hash(data: Data(page.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            return Key(asset: "motion:" + digest, proven: true, offset: 0, file: clip.sourceURL.path)
        }
        guard let media = Self.media(of: clip) else { return Key(asset: "", proven: false, offset: 0, file: clip.sourceURL.path) }
        let path = media.url.standardizedFileURL.path
        if let hash = hashes[path] { return Key(asset: "sha256:" + hash, proven: true, offset: media.offset, file: path) }
        return Key(asset: "path:" + path, proven: false, offset: media.offset, file: path)
    }

    /// Every media file of these timelines, hashed now when `compute` (a job), or only what this Mac remembers.
    static func resolve(_ states: [TimelineState], compute: Bool) async -> EditAssetKeys {
        var urls: [String: URL] = [:]
        for clip in states.flatMap(\.allClips) {
            if let media = media(of: clip) { urls[media.url.standardizedFileURL.path] = media.url }
        }
        var keys = EditAssetKeys()
        for (path, url) in urls {
            let hash = compute ? await EditContentHashes.shared.hash(url) : EditContentHashes.shared.known(url)
            if let hash { keys.hashes[path] = hash }
        }
        return keys
    }
}

enum EditSnapshotAdapter {
    /// `provenance`: where the sounds came from (`AIListenVoiceCheck.provenance()`, read on the main actor), for each sound's
    /// role: a clip's saved role first, as the delivery checks name it.
    static func snapshot(of state: TimelineState, keys: EditAssetKeys,
                         provenance: AIListenVoicePlan.Provenance = AIListenVoicePlan.Provenance()) -> EditSnapshot {
        EditSnapshot(output: output(state), tracks: pictureTracks(state, keys) + soundTracks(state, keys, provenance: provenance),
                     subtitles: subtitles(state), items: items(state))
    }

    /// What a clip's sound is, as the delivery checks name it (its saved role, else where it came from).
    static func role(of clip: EditClip, provenance: AIListenVoicePlan.Provenance) -> String {
        (clip.soundRole.map(DeliverySoundRole.init) ?? DeliverySoundRole(provenance.kind(of: clip))).rawValue
    }

    /// Both subtitle tracks' cues, each with its hiding and its other settings.
    static func subtitles(_ state: TimelineState) -> [SnapshotCue] {
        let hidden = state.subtitleCompanion?.hiddenCueIDs ?? []
        func cues(_ document: SubtitleDocumentModel?, _ track: SnapshotCue.Track) -> [SnapshotCue] {
            (document?.cues ?? []).map { cue in
                SnapshotCue(id: cue.id.uuidString, start: cue.start, end: cue.end, text: cue.text, track: track,
                            hidden: hidden.contains(cue.id), settings: EditSnapshotSettings.cue(cue))
            }
        }
        return cues(state.subtitle, .original) + cues(state.subtitleCompanion?.translation, .translation)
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

    /// An entrance or exit animation as an edge's effect: its kind and intensity, "" without one.
    private static func effect(_ kind: ClipPresetKind, _ animation: ClipPresetAnimation) -> String {
        kind == .none ? "" : "\(kind.rawValue)@\(animation.intensity)"
    }

    private static func picture(_ clip: EditClip, own: EditClip?, keys: EditAssetKeys, hidden: Bool,
                                before: (overlap: Double, kind: String), after: (overlap: Double, kind: String)) -> SnapshotPiece {
        let key = keys.key(for: clip)
        return SnapshotPiece(
            id: clip.id.uuidString, asset: key.asset, assetProven: key.proven, file: key.file, start: clip.timelineStart,
            end: clip.timelineEnd, sourceStart: clip.sourceStart + key.offset, speed: clip.speed,
            settings: EditSnapshotSettings.clip(clip, picture: true),
            head: SnapshotEdge(fade: clip.videoFadeInDuration, transition: before.overlap, kind: before.kind,
                               effect: effect(clip.presetAnimation.entrance, clip.presetAnimation)),
            tail: SnapshotEdge(fade: clip.videoFadeOutDuration, transition: after.overlap, kind: after.kind,
                               effect: effect(clip.presetAnimation.exit, clip.presetAnimation)),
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
                return SnapshotPiece(
                    id: clip.id.uuidString, asset: key.asset, assetProven: key.proven, file: key.file, start: segment.start,
                    end: segment.end, sourceStart: segment.sourceStart + key.offset, speed: segment.speed,
                    settings: EditSnapshotSettings.clip(clip, picture: false),
                    head: SnapshotEdge(fade: clip.fadeInDuration,
                                       transition: index.map { $0 > 0 ? copy.transitionOverlap(afterMainIndex: $0 - 1) : 0 } ?? 0),
                    tail: SnapshotEdge(fade: clip.fadeOutDuration, transition: index.map { copy.transitionOverlap(afterMainIndex: $0) } ?? 0),
                    link: clip.linkGroup?.uuidString, level: Double(config.master) * Double(track.fader) * Double(loudest),
                    isAudioOnly: clip.isAudioOnly, ownSource: ownWindow(clip, offset: key.offset),
                    role: role(of: clip, provenance: provenance)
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
