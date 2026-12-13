import Foundation

// MARK: - Is the picture of every visible motion there?
//
// Owns: one answer for everything that needs the movies (the export panel, export_video, inspect_video of the timeline, look, get_timeline),
// asked of the drive from a timeline snapshot, never read off what the screen last showed. The export graph asks it once more right before
// ffmpeg starts, on its own background thread.
// Does not own: getting them back (WebMotionRecovery), what the AI is told (AIMotionFiles).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

enum WebMotionReadiness: Equatable, Sendable {
    case ready
    /// Cleaned up on purpose: somebody has to ask for them again. `clips`: every one without a picture; `seconds`: rendering them.
    case cleaned(clips: [UUID], movies: Int, seconds: Double)
    /// Missing otherwise: recovery is rendering them.
    case restoring(clips: [UUID])

    /// The motions an export of this timeline shows; with `times` only those visible at one of these moments.
    static func of(_ state: TimelineState, projectURL: URL?, at times: [Double]? = nil) async -> WebMotionReadiness {
        await of(VideoEditExportGraph.visibleMotions(state).filter { clip in
            times?.contains { clip.timelineStart <= $0 && $0 < clip.timelineEnd } ?? true
        }, projectURL: projectURL)
    }

    static func of(_ clips: [EditClip], projectURL: URL?) async -> WebMotionReadiness {
        guard clips.contains(where: { $0.webMotion != nil }) else { return .ready }
        return await MediaReadQueue.run(on: WebMotionCacheFiles.queue) { look(clips, projectURL: projectURL) }
    }

    /// Asks the drive on the caller's thread.
    static func look(_ clips: [EditClip], projectURL: URL?) -> WebMotionReadiness {
        var cleaned: [UUID] = [], lost: [UUID] = [], seconds: [URL: Double] = [:]
        for clip in clips {
            guard let cache = WebMotionProjectFiles.cache(for: clip, projectURL: projectURL, exists: WebMotionProjectFiles.onDrive),
                  cache.missing else { continue }
            if cache.cleaned {
                cleaned.append(clip.id)
                seconds[cache.sourceURL] = WebMotionProjectFiles.CleanMark.read(beside: cache.sourceURL)?.seconds ?? 0
            } else {
                lost.append(clip.id)
            }
        }
        if !cleaned.isEmpty { return .cleaned(clips: cleaned + lost, movies: seconds.count, seconds: seconds.values.reduce(0, +)) }
        return lost.isEmpty ? .ready : .restoring(clips: lost)
    }

    /// What the person reads instead of an export; nil when there is nothing to say.
    var message: String? {
        switch self {
        case .ready: nil
        case .restoring: L10n("Motion is still being rebuilt. Wait for rendering to finish before exporting.")
        case .cleaned(_, _, let seconds):
            String(format: L10n("The motion files were cleaned up, so there is no picture yet. Click Render Again above the preview first (%@), then export."),
                   WebMotionEstimate.about(seconds))
        }
    }
}
