import Foundation

// MARK: - Jumping to one of the receipt's spots, and watching only them (edit receipt plan section 9)
//
// What it covers: the AI banner popover's two ways to the spots of a round. A click on a spot moves the playhead to its start,
// paused, with a positioned seek (`jump`). "Watch only these spots" plays them one after another (`watch`): each from its start
// to its end (the receipt pads what changed by a second on each side), every start a positioned one (the playhead placed and
// its picture primed before Play starts sound and picture together: docs/architecture/playback-start.md), every stop from the
// master clock's own tick (PlaybackStop, as at the timeline's end), then the next. Scrubbing, Play, Pause or any edit ends the
// list: the clock drops the stop (any placement, any pause; VideoEditProject.documentDidChange on an edit) and nothing of the
// list is kept anywhere else.
// What it doesn't: the stop itself (PlaybackStop), which spots there are (the receipt), the popover (AIRoundReceiptView).

@MainActor
enum SpotPlayer {
    /// The playhead to `time` (clamped to the film), paused.
    static func jump(to time: Double, in project: VideoEditProject) {
        project.clock.pause()   // also a Play still pending between two spots: it would start at the new place otherwise
        project.seekFromTimeline(time: time)
    }

    /// Plays `spots` (timeline seconds) one after another. Without the audio engine there is no master clock to stop them:
    /// nothing happens (the editor always has one once its preview is built).
    static func watch(_ spots: [ClosedRange<Double>], in project: VideoEditProject) {
        guard !spots.isEmpty, project.clock.audioSource != nil else { return }
        project.clock.pause()   // a list already playing ends here
        play(spots[...], in: project)
    }

    private static func play(_ spots: ArraySlice<ClosedRange<Double>>, in project: VideoEditProject) {
        let clock = project.clock
        guard let spot = spots.first else {
            clock.stop = nil   // the last one was reached: the playhead stays on its end
            return
        }
        project.seekFromTimeline(time: spot.lowerBound)   // positioned: Play below waits for the picture, then starts both
        clock.stop = PlaybackStop(on: clock, at: spot.upperBound, reached: { [weak project] in
            MainActor.assumeIsolated {
                guard let project else { return }
                play(spots.dropFirst(), in: project)
            }
        }, dropped: {})
        clock.play()
    }
}
