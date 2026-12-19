import Foundation

// MARK: - The clips on screen that a timeline's picture leaves out
//
// What it covers: which picture clips on screen at some moments the composition couldn't put in (their file can't be opened, has
// nothing left in the range they use, or is still being converted: the composition only knows that it failed, not why). The preview
// draws nothing for them, so what shows there instead isn't the film's: a timeline look names them (`clips_without_picture`), and
// inspect_video names those at any sampled moment and reports no black picture over one. Motions too; one whose movie is missing
// also says so its own way (AIMotionFiles: the look leaves it to that, inspect_video doesn't start). A moment that can't be read in
// a clip that was put in is AIFrameComposer's.
// What it doesn't: putting clips in (VideoEditCompositionBuilder, whose `leftOut` this reads), why a file can't be read
// (AIUnreadableVideo).

enum AIClipsWithoutPicture {
    static func onScreen(_ state: TimelineState, at times: [Double], leftOut: Set<UUID>) -> [EditClip] {
        var seen: Set<UUID> = []
        return times.flatMap { ClipCoverage.onScreen(in: state, at: $0).map(\.clip) }.filter {
            !$0.isAudioOnly && (leftOut.contains($0.id) || $0.needsStillConversion) && seen.insert($0.id).inserted
        }
    }
}
