import AVFoundation
import Foundation

// MARK: - The clips on screen whose file can't be opened at all
//
// What it covers: which picture clips on screen at some moments have a file macOS can't open (gone, on an ejected drive, still
// being written or converted). The preview draws nothing for them, so a black or bare picture there isn't the film's: a timeline
// look names them (`clips_without_picture`), inspect_video reports no black picture over one. Motions without a movie say so
// their own way (AIMotionFiles); a file that opens but can't be read at a moment is AIFrameComposer's.
// What it doesn't: why a file can't be read (AIUnreadableVideo), reading pictures.

enum AIClipsWithoutPicture {
    static func onScreen(_ state: TimelineState, at times: [Double]) async -> [EditClip] {
        var opens: [URL: Bool] = [:]
        var result: [EditClip] = []
        for clip in times.flatMap({ ClipCoverage.onScreen(in: state, at: $0).map(\.clip) })
        where !clip.isAudioOnly && clip.webMotion == nil && !result.contains(where: { $0.id == clip.id }) {
            if opens[clip.sourceURL] == nil {
                let tracks = try? await MediaAssetCache.asset(for: clip.sourceURL).asset.loadTracks(withMediaType: .video)
                opens[clip.sourceURL] = tracks?.isEmpty == false
            }
            if opens[clip.sourceURL] == false { result.append(clip) }
        }
        return result
    }
}
