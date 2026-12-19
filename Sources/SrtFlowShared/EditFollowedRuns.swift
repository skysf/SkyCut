import Foundation

// MARK: - The runs of clips that kept to a code shot's moment, known before the tracks are matched (code-shots plan section 9)
//
// What it covers: for each clip proven to have kept to its moment, which moved or stayed (EditMoments.kept: itself, or the one whose tied
// second it took over), the run that holds it before and after with its content as it was: the same run, wherever it is now. On its own
// track where it was (`stayed`: a fixed point for the runs around it), or elsewhere on it (`moved`); on another one, where it landed because
// it met a clip (the App's TimelineLinkageLanding): its own move from track to track. None is ever matched with another run just like it
// (Codex CXSHOTS8 R2 and the fresh review after it).
// What it doesn't: a clip whose run changed otherwise, a part that left its neighbour's run or joined it included: matched like any other.
// Cost: linear in the runs' clips; nothing without followers.

struct EditFollowedRuns {
    struct Track {
        /// The same run on this track on both sides: where it was, or elsewhere.
        var stayed: [RunPair] = []
        var moved: [RunPair] = []
        /// Runs that are on another track now, and runs that came from one.
        var left: Set<Int> = []
        var came: Set<Int> = []
    }

    private(set) var tracks: [String: Track] = [:]
    private(set) var laneMoves: [CrossTrackMove] = []

    /// `clips`: who each was before, and is now.
    init(of clips: [(before: String, after: String)], before: (snapshot: EditSnapshot, runs: [String: [EditRun]]),
         after: (snapshot: EditSnapshot, runs: [String: [EditRun]]), epsilon: Double) {
        guard !clips.isEmpty else { return }
        typealias Place = (track: String, index: Int, run: EditRun)
        /// The run of each clip, on a picture and on a sound track.
        func places(_ side: (snapshot: EditSnapshot, runs: [String: [EditRun]])) -> [String: Place] {
            var result: [String: Place] = [:]
            for track in side.snapshot.tracks {
                for (index, run) in (side.runs[track.id] ?? []).enumerated() {
                    for clip in run.pieces where result["\(track.kind.rawValue):\(clip)"] == nil { result["\(track.kind.rawValue):\(clip)"] = (track.id, index, run) }
                }
            }
            return result
        }
        let was = places(before), now = places(after)
        var taken: Set<String> = []   // two followers in one run: that run once
        for kind in [SnapshotTrack.Kind.picture, .sound] {
            for clip in clips {
                guard let a = was["\(kind.rawValue):\(clip.before)"], let b = now["\(kind.rawValue):\(clip.after)"],
                      a.run.sameContent(as: b.run, epsilon: epsilon), !taken.contains("before \(a.track)#\(a.index)"),
                      !taken.contains("after \(b.track)#\(b.index)") else { continue }
                taken.formUnion(["before \(a.track)#\(a.index)", "after \(b.track)#\(b.index)"])
                if a.track == b.track {
                    let list = abs(b.run.start - a.run.start) <= epsilon ? \Track.stayed : \Track.moved
                    tracks[a.track, default: Track()][keyPath: list].append(RunPair(before: a.index, after: b.index))
                } else {
                    tracks[a.track, default: Track()].left.insert(a.index)
                    tracks[b.track, default: Track()].came.insert(b.index)
                    laneMoves.append(CrossTrackMove(beforeTrack: a.track, before: a.index, afterTrack: b.track, after: b.index))
                }
            }
        }
    }
}
