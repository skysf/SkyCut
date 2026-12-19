import Foundation
import SrtFlowWebMotionKit

// One render and one timeline commit for both UI and AI. Async preparation never replaces a newer clip or another document.
@MainActor
enum WebMotionActions {
    struct Placement {
        var clip: EditClip
        var rendered: WebMotionCache.Rendered
        var warnings: [String]
        /// A whole render of a shot that was drawn in parts: its earlier parts are gone (the answer says so in plain words).
        var droppedParts = false
        /// A range render: what it drew and kept (the answer gives the range asked for and the one drawn).
        var part: WebMotionPartRender.Plan? = nil
    }

    /// The cache file changes with its inputs, so undo continues to reference the preceding render. `range` (page seconds) draws only
    /// those frames of the clip's shot over its movie as it is (WebMotionPartRender); `strict`: the AI asked for this render in this call;
    /// `whole`: an explicit whole render (set_motion without range that isn't only a move or a new name, the inspector's Re-render):
    /// a shot drawn in parts is drawn again whole with its newest page, and a movie from before code shots is drawn again once so its
    /// receipt binds it (Codex CXSHOTS4 C6). Anything else reuses the shot's movie as it is.
    static func place(record: WebMotionClipRecord, replacing id: UUID? = nil, at: Double? = nil, hitAt: Double? = nil,
                      preferring target: TrackDropTarget? = nil, range: ClosedRange<Double>? = nil, strict: Bool = false,
                      whole: Bool = false, project: VideoEditProject) async throws -> Placement {
        var record = try WebMotionParameters.normalized(record)
        try WebMotionValidation.validate(record)
        let generation = project.documentGeneration
        let before = id.flatMap { project.state.clip(with: $0) }
        let sourceLane = WebMotionSourceLane.capture(id, in: project.state)
        if id != nil, before?.webMotion == nil { throw AIToolError(L10n("clip_id must identify an existing web-motion clip.")) }
        // A whole render draws every frame with the newest page: a recipe of parts stays only for a move or a new name.
        let droppedParts = range == nil && (record.parts != nil || !record.earlier.isEmpty) && (whole || !sameDrawing(record, before?.webMotion))
        if droppedParts { (record.parts, record.earlier) = (nil, []) }
        let start = try startTime(record, before: before, at: at, hitAt: hitAt)
        let requested = target ?? before.flatMap { project.state.location(of: $0.id)?.track }.flatMap { slot -> TrackDropTarget? in
            if case .overlay(let index) = slot { return .overlay(index) }
            return nil
        } ?? (project.state.overlayTracks.isEmpty ? .newOverlayTop : .overlay(0))
        try requireUpperTrack(requested)
        let laneID: UUID?
        if case .overlay(let index) = requested, project.state.overlayTracks.indices.contains(index),
           !project.state.overlayTracks[index].isHidden { laneID = project.state.overlayTracks[index].id }
        else { laneID = nil }
        let key = "\(generation):\(id?.uuidString ?? UUID().uuidString)"
        guard WebMotionActivity.claim(key) else { throw AIToolError(L10n("This motion is already rendering. Wait for that render to finish.")) }
        defer { WebMotionActivity.release(key) }
        let directory = cacheDirectory(for: project)
        var part: WebMotionPartRender.Plan?
        if let range, let before {
            let planned = try await WebMotionPartRender.plan(record, over: before, from: range.lowerBound, to: range.upperBound,
                                                             cleaningUp: WebMotionRecovery.cleaningUp(project))
            (record, part) = (planned.record, planned.plan)
        } else if range != nil {
            throw AIToolError(L10n("clip_id must identify an existing web-motion clip."))
        }
        let made = try await WebMotionCache.render(record, directory: directory, strict: strict, whole: whole && range == nil, part: part)
        let probed = await MediaProbe.probe(url: made.file, ffmpeg: nil)
        try Task.checkCancellation()
        guard project.isCurrentGeneration(generation) else {
            throw AIToolError(L10n("The project, clip, or source track changed during rendering. The movie was kept in the cache; no edit was applied."))
        }
        // The last await before the commit: from here to `commit` nothing else runs.
        let (rendered, info) = try await inCurrentFolder(made, info: try probed.get(), project: project, generation: generation,
                                                         strict: strict, whole: whole && range == nil)
        // The clip (its recipe included), its lane and, for a part render, the movie it kept samples of (plan 7.7).
        guard project.isCurrentGeneration(generation),
              id == nil || (WebMotionProjectFiles.sameEdit(project.state.clip(with: id!), before)
                && WebMotionSourceLane.capture(id, in: project.state) == sourceLane),
              part.map({ $0.stillKept(by: project.state.clip(with: id!)) }) ?? true else {
            throw AIToolError(L10n("The project, clip, or source track changed during rendering. The movie was kept in the cache; no edit was applied."))
        }
        let prepared = try preparedClip(before, rendered: rendered, info: info, start: start)
        // A range keeps the shot's length and timing, and so does a render that names no place and keeps its length (the whole render
        // that binds a movie from before code shots): it stays in its slot, on V1 too, never moved to an upper track (CXSHOTS4 C10).
        let unmoved = target == nil && at == nil && hitAt == nil && before.map { abs($0.timelineDuration - prepared.timelineDuration) < 0.000001 } == true
        let placed = try commit(prepared, replacing: id, requested: requested, laneID: laneID, explicitTarget: target,
                                inPlace: part != nil || unmoved, project: project)
        return Placement(clip: placed, rendered: rendered, warnings: WebMotionEnvironment.warnings(for: rendered.record), droppedParts: droppedParts,
                         part: part)
    }

    /// The same drawing: nothing but its name, its form's fields, the template it came from and its render facts differs.
    private static func sameDrawing(_ record: WebMotionClipRecord, _ before: WebMotionClipRecord?) -> Bool {
        guard var before else { return false }
        var record = record
        (record.provenance, before.provenance) = (nil, nil)
        (record.name, record.parameterFields, record.templateID) = (before.name, before.parameterFields, before.templateID)
        return record == before
    }

    private static func preparedClip(_ before: EditClip?, rendered: WebMotionCache.Rendered,
                                     info: MediaInfo, start: Double) throws -> EditClip {
        var clip = before ?? EditClip(sourceURL: rendered.file, sourceDuration: info.duration, timelineStart: start)
        clip.sourceURL = rendered.file
        clip.webMotion = rendered.record
        clip.info = info
        if let before {
            // Parameter-only edits retain the cut, speed, effects and placement. Changing source duration on a whole clip
            // changes its length; a trimmed/split clip keeps its source range when the new movie can still cover it.
            if isWhole(before) {
                clip.sourceDuration = info.duration
            }
            guard clip.sourceStart + clip.sourceDuration <= info.duration + 0.000001 else {
                throw AIToolError(L10n("The new duration does not cover this trimmed clip. Increase duration or shorten the clip first."))
            }
        }
        clip.timelineStart = start
        return clip
    }

    private static func commit(_ prepared: EditClip, replacing id: UUID?, requested: TrackDropTarget, laneID: UUID?,
                               explicitTarget: TrackDropTarget?, inPlace: Bool, project: VideoEditProject) throws -> EditClip {
        let start = prepared.timelineStart
        let keepsLane: Bool
        if let id, inPlace, project.state.location(of: id) != nil {
            keepsLane = true
        } else if let id, explicitTarget == nil, let location = project.state.location(of: id), !location.track.isMain, !location.track.isAudio {
            let busy = project.state[track: location.track].filter { $0.id != id }
                .map { TimelineSpan(start: $0.timelineStart, end: $0.timelineEnd) }
            keepsLane = TimelineState.fits(start: start, duration: prepared.timelineDuration, among: busy)
            if !keepsLane, project.state.isLaneHidden(location.track) {
                throw AIToolError(L10n("The new motion duration overlaps another clip on its hidden track. Shorten it or choose another upper track."))
            }
        } else { keepsLane = false }
        AIUndoGrouping.step(project.effectiveUndoManager) {
            project.perform { state in
                if let id, keepsLane {
                    state.update(id) { $0 = prepared }
                    return
                }
                if let id, let location = state.location(of: id) {
                    var clips = state[track: location.track]
                    clips.removeAll { $0.id == id }
                    state[track: location.track] = clips
                }
                let resolved: TrackDropTarget
                if case .overlay = requested {
                    resolved = laneID.flatMap { id in state.overlayTracks.firstIndex { $0.id == id && !$0.isHidden } }
                        .map(TrackDropTarget.overlay) ?? .newOverlayTop
                } else { resolved = requested }
                let landing = state.mediaImportLandings([.init(duration: prepared.timelineDuration, isAudio: false)],
                                                       firstStart: start, preferring: resolved)
                state.insertImported([prepared], at: landing)
            }
        }
        guard let placed = project.state.clip(with: prepared.id) else { throw AIToolError(L10n("The rendered motion could not be placed.")) }
        return placed
    }

    static func startTime(_ record: WebMotionClipRecord, before: EditClip?, at: Double?, hitAt: Double?) throws -> Double {
        guard at == nil || hitAt == nil else { throw AIToolError(L10n("Pass at or hit_at, not both.")) }
        if hitAt != nil, let before, !isWhole(before),
           record.hitTime < before.sourceStart || record.hitTime >= before.sourceStart + before.sourceDuration {
            throw AIToolError(L10n("The hit is outside this trimmed clip. Choose a hit inside its source range first."))
        }
        let localHit = (record.hitTime - (before?.sourceStart ?? 0)) / max(0.05, before?.speed ?? 1)
        let start = at ?? hitAt.map { $0 - localHit } ?? before?.timelineStart ?? 0
        guard start.isFinite, start >= 0 else {
            throw AIToolError(L10n("The requested hit would start before the timeline. Move hit_at later or reduce hit."))
        }
        return start
    }

    private static func isWhole(_ clip: EditClip) -> Bool {
        abs(clip.sourceStart) < 0.000001 && abs(clip.sourceDuration - (clip.info?.duration ?? clip.webMotion?.duration ?? 0)) < 0.000001
    }

    static func requireUpperTrack(_ target: TrackDropTarget) throws {
        switch target {
        case .overlay, .newOverlayTop, .insertOverlay: return
        default: throw AIToolError(L10n("Web motion needs an upper video track (V2 or higher)."))
        }
    }

    /// For the checks only: runs on the main actor right before a finished render looks at its project's motion folder again.
    static var beforeFolderCheckForChecks: (@MainActor (VideoEditProject) -> Void)?

    /// The movie as it lies in the project's motion folder now, with its facts (`info`: probed from that very file). A Save As during the
    /// render moves that folder without a new document generation (docs/plans/2026-12-18-code-shots.md, Fact 11), so the render is carried
    /// there first as a pair (`WebMotionReceipts.carry`): a valid pair already there is taken with its own result and probed again, never
    /// this render's facts on another file (Codex CXSHOTS3 B2), and a mark there goes. Recovery, Render Again and a cleaned clip taking
    /// today's movie land through it too. Throws when the folder keeps moving. A pair taken there gives the clip its record as well (its
    /// moments, how each part draws) and counts as a cache hit, and is taken only when it shows what this render must (`adoptable`,
    /// Codex CXSHOTS4 C1, C4).
    static func inCurrentFolder(_ rendered: WebMotionCache.Rendered, info: MediaInfo, project: VideoEditProject, generation: Int,
                                strict: Bool = false, whole: Bool = false) async throws -> (WebMotionCache.Rendered, MediaInfo) {
        beforeFolderCheckForChecks?(project)
        var (rendered, info) = (rendered, info)
        for _ in 0..<3 {
            // Never into another document's folder: the one this render began for must still be open, and the work still wanted.
            guard project.isCurrentGeneration(generation), !Task.isCancelled else { break }
            let folder = cacheDirectory(for: project)
            guard rendered.file.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL else { return (rendered, info) }
            let (source, result, parts) = (rendered.file, rendered.result, rendered.record.parts)
            // The names its movie may have there, the one it has now first (another movie there keeps its name; CXSHOTS6 R1).
            let names = rendered.names.isEmpty ? [rendered.file.lastPathComponent] : rendered.names.map { "motion-\($0).mov" }
            let destinations = names.map { folder.appendingPathComponent($0) }
            let carried = try await MediaReadQueue.run(on: WebMotionCacheFiles.queue) {
                Result {
                    let carried = try WebMotionReceipts.carry(source, result: result, to: destinations,
                                                              accepts: { adoptable($0, as: result, parts: parts, strict: strict, whole: whole) })
                    WebMotionProjectFiles.CleanMark.remove(beside: destinations[carried.index])
                    return carried
                }
            }.get()
            (rendered.file, rendered.result) = (destinations[carried.index], carried.result)
            if carried.index > 0, rendered.names.indices.contains(carried.index) {
                let name = rendered.names[carried.index]
                rendered.record.provenance?.fingerprint = name
                rendered.names = [name] + rendered.names.filter { $0 != name }
            }
            if carried.adopted {
                (rendered.record, rendered.cacheHit) = (WebMotionCache.recording(carried.result, in: rendered.record), true)
                info = try await MediaProbe.probe(url: rendered.file, ffmpeg: nil).get()
            }
        }
        throw AIToolError(L10n("The project, clip, or source track changed during rendering. The movie was kept in the cache; no edit was applied."))
    }

    /// A pair found in the project's folder stands for a render when it shows what that render does: the same moments (any, when the
    /// render knows none: a movie from before them), each part of a shot drawn in parts as this render drew it, none read from a malformed
    /// declaration for a call that asked, and a bound receipt for an explicit whole render.
    nonisolated static func adoptable(_ there: WebMotionResult, as mine: WebMotionResult, parts: WebMotionClipParts?, strict: Bool,
                                      whole: Bool) -> Bool {
        (mine.moments == nil || there.moments == mine.moments) && !(strict && there.readMomentsAsNone)
            && (parts.map { WebMotionParts.drawnTheSame($0, frameHashes: there.frameHashes) } ?? true)
            && (!whole || WebMotionReceipts.complete(there))
    }

    static func cacheDirectory(for project: VideoEditProject) -> URL {
        if let url = project.documentURL { return WebMotionProjectFiles.directory(for: url) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("SrtFlow/Motion/\(project.documentGeneration)", isDirectory: true)
    }
}

// Transient per-document render ownership; it never enters the project file or drives timeline view updates.
@MainActor
enum WebMotionActivity {
    private static var active: Set<String> = []
    static func claim(_ key: String) -> Bool { active.insert(key).inserted }
    static func release(_ key: String) { active.remove(key) }
}
