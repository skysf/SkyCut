import Combine
import Foundation

// MARK: - A stop before the timeline's end, kept by the player clock (the AI banner's "Watch only these spots")
//
// What it covers: one place where playback stops before the timeline's end (`PlayerClock.stop`). The master clock's own tick
// (the audio engine's timer in `PlayerClock.attachAudioSource`, the one that ends playback at the timeline's end) stops both
// streams there exactly as at the end (`finishAtEnd`: sound and picture paused, the playhead placed on it), then hands over
// to whoever set it: the spot player starts the next spot with a positioned seek and Play, so the sound never runs ahead of
// a placed picture (docs/architecture/playback-start.md). Anything else that stops or moves playback first drops it: any
// `pause()` (the person's Pause or Space, a project switch, a failed item), any placement of the playhead (`PlayerClock.placed`:
// a click or a drag on the timeline, a subtitle, a keyframe, Return, a new document, the timeline's end), any edit
// (VideoEditProject.documentDidChange). Only the preview's own placements keep it: the clock landing both again where the
// sound already is while it plays (drift too far, an output restarted under the picture), and a rebuilt preview placing its
// playhead back where it was (`PlayerClock.placeBack`: a new item for an optimized-media swap or a relink, a Play pending
// through it; Codex CXRCPT5 finding 7). No view subscribes to anything for it.
// What it doesn't: which spots, in what order (SpotPlayer); the timeline's end (PlayerClock).

final class PlaybackStop {
    /// Timeline seconds where playback stops.
    let time: TimeInterval
    /// How close to the sound a placement made while it plays is the clock landing both again there (drift, an output restart:
    /// they place the playhead at the sound's own position read in the same turn), not a seek by anyone.
    static let landing: TimeInterval = 0.001

    private weak var clock: PlayerClock?
    private var onReached: (() -> Void)?
    private var onDropped: (() -> Void)?
    private var placements: AnyCancellable?
    /// The preview is placing its playhead back after a rebuild (`PlayerClock.placeBack`): not a seek by anyone.
    fileprivate var placingBack = false

    /// `reached`: playback stopped here, from the tick, on the main thread; `dropped`: something else came first.
    init(on clock: PlayerClock, at time: TimeInterval, reached: @escaping () -> Void, dropped: @escaping () -> Void) {
        self.time = time
        self.clock = clock
        onReached = reached
        onDropped = dropped
        placements = clock.placed.sink { [weak self] placement in self?.placed(placement) }
    }

    /// The tick's question at `position`. Reached: `stopping` stops playback there as at the end, then whoever set it goes on;
    /// true. Not yet, or no longer armed (reached or dropped): false.
    func reached(at position: TimeInterval, stopping: (TimeInterval) -> Void) -> Bool {
        guard let next = onReached, position >= time else { return false }
        disarm()
        stopping(time)
        next()
        return true
    }

    /// Something else stopped or moved playback first (the clock calls it when its `stop` is replaced or cleared).
    func drop() {
        let dropped = onDropped
        disarm()
        dropped?()
    }

    private func disarm() {
        onReached = nil
        onDropped = nil
        placements = nil
    }

    private func placed(_ placement: PlayheadPlacement) {
        if placingBack { return }
        if let source = clock?.audioSource, source.isPlaying, abs(placement.time - source.playhead) <= Self.landing { return }
        if let clock, clock.stop === self { clock.stop = nil } else { drop() }
    }
}

extension PlayerClock {
    /// A rebuilt preview (VideoEditProject.scheduleRebuild: an edit's, an optimized-media swap's, a relink's) places its new
    /// item's playhead back where it was, precisely, so a Play still pending starts from a placed, primed picture. The preview's
    /// own placement, not navigation: a stop before the end stays armed through it (a spot being watched went on past its end
    /// when a rebuild landed during its positioned or cold start, Codex CXRCPT5 finding 7). An edit has cleared it already.
    func placeBack(at seconds: TimeInterval) {
        let kept = stop
        kept?.placingBack = true
        seek(to: seconds, precise: true)
        kept?.placingBack = false
    }
}
