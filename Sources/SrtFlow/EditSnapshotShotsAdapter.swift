import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - A timeline's code shots and ties, for the edit receipt's snapshot (code-shots plan section 9)
//
// What it covers: what the snapshot gains for code shots (SrtFlowShared's EditSnapshotShots), from the timeline's own records: each
// web-motion clip's piece with its moments where it puts them (SrtFlowShared's `MotionMomentTimes`, the linkage epsilon: one rule),
// its movie's key and where it was drawn (the record's provenance), its method, a composite's base and the page seconds its last part
// render drew (the recipe's newest encode), and the movie's SHA-256 its receipt binds, when the keys carry one (EditAssetKeys.movies);
// every tied item with where its anchor sits and what moves with it (TimelineMomentFollow: the same items, anchors and voice rule as
// linkage rule 14); every heard voice; the Linkage switch as frozen with the side. Reads values only: no file, no clock, no project.
// What it doesn't: comparing (SrtFlowShared's EditMoments), the rest of the snapshot (EditSnapshotAdapter), which movie digest is known
// (EditAssetKeys.movieDigests).
// Cost: one pass over the clips; ties and voices only when something is tied (TimelineMomentFollow.hasTies).

enum EditSnapshotShotsAdapter {
    static func fill(_ snapshot: inout EditSnapshot, from state: TimelineState, keys: EditAssetKeys, linkage: Bool?) {
        snapshot.linkage = linkage
        var names: [UUID: String] = [:]
        for clip in state.mainClips { names[clip.id] = "V1" }
        for (index, lane) in state.overlayTracks.enumerated() { for clip in lane.clips { names[clip.id] = "V\(index + 2)" } }
        for (index, lane) in state.audioTracks.enumerated() { for clip in lane.clips { names[clip.id] = "A\(index + 1)" } }
        for clip in state.mainClips + state.laneClips {
            guard let record = clip.webMotion else { continue }
            snapshot.shots.append(shot(clip, record, track: names[clip.id] ?? "", keys: keys))
        }
        guard TimelineMomentFollow.hasTies(state) else { return }
        let voices = TimelineMomentFollow.heardVoices(in: state)
        let followers = Self.followers(in: state)
        for item in TimelineMomentFollow.tied(in: state) {
            snapshot.ties.append(SnapshotTie(
                item: item.id.uuidString, kind: kind(item.kind), shot: item.tie.shot.uuidString, moment: item.tie.moment,
                offset: item.tie.offset, anchorAt: item.anchorTime, start: item.start, end: item.end, voice: voices[item.id] != nil,
                followers: followers[item.id] ?? []))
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

    static func shot(_ clip: EditClip, _ record: WebMotionClipRecord, track: String, keys: EditAssetKeys) -> SnapshotShot {
        let piece = MomentPiece(timelineStart: clip.timelineStart, sourceStart: clip.sourceStart, sourceDuration: clip.sourceDuration,
                                speed: max(clip.speed, 1e-9))
        let provenance = record.provenance
        let moments = provenance?.moments.map { stored in
            stored.map { moment in
                SnapshotMoment(name: moment.name, local: moment.time, at: MotionMomentTimes.time(of: moment.time, in: piece),
                               shown: MotionMomentTimes.shows(moment.time, in: piece, epsilon: TimelineLinkage.epsilon))
            }
        }
        let environment = provenance.map { "\($0.renderer)|\($0.macOSBuild.isEmpty ? $0.macOS : $0.macOSBuild)|\($0.webKit)" } ?? ""
        return SnapshotShot(
            id: clip.id.uuidString, track: track, start: clip.timelineStart, end: clip.timelineEnd, sourceStart: clip.sourceStart,
            speed: clip.speed, page: keys.key(for: clip).asset, movie: provenance?.fingerprint, environment: environment,
            moments: moments, method: provenance?.method.map { SnapshotMethod(used: $0.used, wanted: $0.wanted, why: $0.why) },
            composite: composite(record), movieDigest: keys.movies[clip.sourceURL.standardizedFileURL.path])
    }

    /// A composite's base and the page seconds its newest encode (its last part render) gives; nil for a shot drawn whole or a recipe
    /// that doesn't read.
    static func composite(_ record: WebMotionClipRecord) -> SnapshotComposite? {
        guard let parts = record.parts, !parts.base.isEmpty, WebMotionParts.problem(with: record) == nil, record.fps > 0 else { return nil }
        let fps = Double(record.fps)
        return SnapshotComposite(base: parts.base, redrawn: parts.parts.filter { $0.encode == 0 }
            .map { SourceSpan(start: Double($0.start) / fps, end: Double($0.end) / fps) })
    }

    /// What moves with each tied item when it follows (TimelineMomentFollow.move, rule 11): a tied line's translations made from it
    /// alone; a tied clip's lines (those whose source names it) and their translations made from them alone.
    static func followers(in state: TimelineState) -> [UUID: [SnapshotFollower]] {
        guard let companion = state.subtitleCompanion else { return [:] }
        var translations: [UUID: [UUID]] = [:]
        for (translation, link) in companion.translationLinks where link.sourceIDs.count == 1 {
            translations[link.sourceIDs[0], default: []].append(translation)
        }
        var result: [UUID: [SnapshotFollower]] = [:]
        func lines(_ ids: [UUID]) -> [SnapshotFollower] {
            ids.flatMap { id in
                [SnapshotFollower(id: id.uuidString, kind: "subtitle")]
                    + (translations[id] ?? []).map { SnapshotFollower(id: $0.uuidString, kind: "translation") }
            }
        }
        for (id, meta) in companion.cueMeta {
            if meta.tie != nil { result[id, default: []] += (translations[id] ?? []).map { SnapshotFollower(id: $0.uuidString, kind: "translation") } }
            if let clip = meta.provenance?.clipID { result[clip, default: []] += lines([id]) }
        }
        return result.mapValues { $0.sorted { $0.id < $1.id } }
    }
}
