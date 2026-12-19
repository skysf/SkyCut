import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - A timeline's code shots and ties, for the edit receipt's snapshot (code-shots plan section 9)
//
// What it covers: what the snapshot gains for code shots (SrtFlowShared's EditSnapshotShots), from the timeline's own records: each
// web-motion clip's piece with its moments, and its page's hit, where it puts them (SrtFlowShared's `MotionMomentTimes`, the linkage
// epsilon: one rule), its movie's key and where it was drawn (the record's provenance), its method, and what the movies' receipts prove of
// a part render when the keys carry it (EditAssetKeys.motionProofs, never the recipe's word alone); the clips the tracks leave out (a
// muted sound, one on a hidden lane: the audio engine's list is of what plays); every tied item with its anchor,
// where that sits and what moves with it (TimelineMomentFollow and CaptionSourceFollow: the same items, anchors, voices and followers as
// linkage rules 11 and 14); every heard voice; the Linkage switch as frozen with the side. Reads values only: no file, no clock, no
// project.
// What it doesn't: comparing (SrtFlowShared's EditMoments), the rest of the snapshot (EditSnapshotAdapter), reading receipts
// (EditAssetKeys).
// Cost: one pass over the clips where they lie (ClipScan); a shot's page is named once a snapshot (its piece has it: canonicalizing and hashing
// every page a second time was most of what block 2 added to a receipt, 2026-12-19); ties, voices and followers only when something is tied
// (TimelineMomentFollow.hasTies).

enum EditSnapshotShotsAdapter {
    static func fill(_ snapshot: inout EditSnapshot, from state: TimelineState, keys: EditAssetKeys, linkage: Bool?) {
        snapshot.linkage = linkage
        // Every clip a track holds, with the media its piece plays; nil for an id whose pieces play different media (two clips of one id in a
        // damaged file, which opens all the same): no piece says what such a clip plays, so a shot names its own page (Codex CXSPEED 1).
        var held: [String: String?] = [:]
        for track in snapshot.tracks { for piece in track.pieces {
            if let known = held[piece.id] { if known != piece.asset { held[piece.id] = .some(nil) } } else { held[piece.id] = .some(piece.asset) }
        } }
        func look(_ clips: [EditClip], on track: String) {
            ClipScan.each(in: clips) { at in
                let id = at.pointee.id.uuidString, piece = held[id]
                if piece == nil {
                    let clip = at.pointee, key = keys.key(for: clip)
                    snapshot.silent.append(SnapshotPlace(id: id, asset: key.asset, start: clip.timelineStart, end: clip.timelineEnd,
                                                         sourceStart: clip.sourceStart + key.offset, speed: clip.speed))
                }
                guard at.pointee.isCodeShot, let record = at.pointee.webMotion else { return }
                let clip = at.pointee, page = piece.flatMap { $0 } ?? keys.key(for: clip).asset
                snapshot.shots.append(shot(clip, record, track: track, page: page, keys: keys))
            }
        }
        look(state.mainClips, on: "V1")
        for (index, lane) in state.overlayTracks.enumerated() { look(lane.clips, on: "V\(index + 2)") }
        for (index, lane) in state.audioTracks.enumerated() { look(lane.clips, on: "A\(index + 1)") }
        guard TimelineMomentFollow.hasTies(state) else { return }
        let voices = TimelineMomentFollow.heardVoices(in: state)
        let followers = Self.followers(in: state)
        // A clip's anchor in its media identity's seconds, as its piece counts them (an upscaled clip's original).
        let offsets = Dictionary(state.laneClips.compactMap { clip in clip.upscale.map { (clip.id, $0.sourceOffset) } },
                                 uniquingKeysWith: { first, _ in first })
        for item in TimelineMomentFollow.tied(in: state) {
            snapshot.ties.append(SnapshotTie(
                item: item.id.uuidString, kind: kind(item.kind), shot: item.tie.shot.uuidString, moment: item.tie.moment,
                offset: item.tie.offset, anchor: item.tie.anchor + (offsets[item.id] ?? 0), anchorAt: item.anchorTime, start: item.start,
                end: item.end, voice: voices[item.id] != nil, followers: followers[item.id] ?? []))
        }
        snapshot.voices = voices.map { SnapshotVoice(id: $0.key.uuidString, start: $0.value.start, end: $0.value.end) }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private static func kind(_ kind: TimelineMomentFollow.Kind) -> String {
        switch kind {
        case .clip: "clip"
        case .text: "text"
        case .shape: "shape"
        case .filter: "filter"
        case .cue: "subtitle"
        }
    }

    /// `page`: the clip's media identity (`EditAssetKeys.key(for:)`), which its piece has already.
    private static func shot(_ clip: EditClip, _ record: WebMotionClipRecord, track: String, page: String, keys: EditAssetKeys) -> SnapshotShot {
        let piece = MomentPiece(timelineStart: clip.timelineStart, sourceStart: clip.sourceStart, sourceDuration: clip.sourceDuration,
                                speed: max(clip.speed, 1e-9))
        let provenance = record.provenance, path = clip.sourceURL.standardizedFileURL.path
        func placed(_ name: String, _ second: Double) -> SnapshotMoment {
            SnapshotMoment(name: name, local: second, at: MotionMomentTimes.time(of: second, in: piece),
                           shown: MotionMomentTimes.shows(second, in: piece, epsilon: TimelineLinkage.epsilon))
        }
        // The hit wherever a tie can name it (TimelineMomentFollow.momentTimes): above 0, in a movie whose moments are known.
        let moments = provenance?.moments?.map { placed($0.name, $0.time) }
        let hit = moments != nil && record.hitTime > 0 ? placed(MotionMoments.hitName, record.hitTime) : nil
        let environment = provenance.map { "\($0.renderer)|\($0.macOSBuild.isEmpty ? $0.macOS : $0.macOSBuild)|\($0.webKit)" } ?? ""
        return SnapshotShot(
            id: clip.id.uuidString, track: track, start: clip.timelineStart, end: clip.timelineEnd, sourceStart: clip.sourceStart,
            speed: clip.speed, page: page, movie: movie(of: clip, provenance), environment: environment,
            moments: moments, hit: hit, method: provenance?.method.map { SnapshotMethod(used: $0.used, wanted: $0.wanted, why: $0.why) },
            composite: keys.partRenders[path], movieDigest: keys.movies[path])
    }

    /// The movie's key: the one its record names, else the one its file's name gives, else the file itself, so two movies are never read as
    /// one because nothing was recorded.
    static func movie(of clip: EditClip, _ provenance: WebMotionClipProvenance?) -> String {
        provenance?.fingerprint ?? WebMotionProjectFiles.fingerprint(ofMovie: clip.sourceURL.lastPathComponent)
            ?? "file:" + clip.sourceURL.standardizedFileURL.path
    }

    /// What moves with each tied item when it follows: a tied line's translations (every line still there that they were made from tied:
    /// TimelineMomentFollow.translations, the same call as the linkage's), a tied clip's lines and the translations that are its words (rule 11: CaptionSourceFollow.voices).
    static func followers(in state: TimelineState) -> [UUID: [SnapshotFollower]] {
        guard let companion = state.subtitleCompanion else { return [:] }
        let originals = Set(state.subtitleCues(of: .original).map(\.id))
        var result: [UUID: [SnapshotFollower]] = [:]
        func add(_ follower: UUID, to item: UUID) {
            result[item, default: []].append(SnapshotFollower(id: follower.uuidString, kind: originals.contains(follower) ? "subtitle" : "translation"))
        }
        let lines = companion.cueMeta.filter { originals.contains($0.key) }.compactMapValues(\.tie)
        for (translation, sources) in TimelineMomentFollow.translations(companion.translationLinks, of: lines, among: originals) {
            for source in Set(sources) { add(translation, to: source) }
        }
        for (cue, voice) in CaptionSourceFollow.voices(in: state) { add(cue, to: voice.clip) }
        return result.mapValues { $0.sorted { $0.id < $1.id } }
    }
}
