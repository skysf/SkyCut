import Foundation
import SrtFlowShared

// Building a receipt with code shots for the checks (ReceiptMomentChecks, ReceiptMomentProofChecks): a 5 s glass shot on V2 at 1 s
// (page seconds = timeline − 1) whose page puts "crack" at 0.5 s and "land" at 2 s (and its hit where it is given), an effect on A1,
// ties (each at its item's own second: its anchor's time less its start, for a clip whose media starts at 0), items and lines, each
// in one call; 30 fps (half a frame: 1/60 s).

enum MomentCase {
    static func shot(_ id: String = "S", page: String = "glass", movie: String? = "m1", start: Double = 1, end: Double = 6,
                     source: Double = 0, track: String = "V2", moments: [(String, Double)]? = [("crack", 0.5), ("land", 2)],
                     hit: Double? = nil, method: SnapshotMethod? = nil, composite: SnapshotComposite? = nil, digest: String? = nil,
                     environment: String = "4|25A|621") -> SnapshotShot {
        let piece = MomentPiece(timelineStart: start, sourceStart: source, sourceDuration: end - start, speed: 1)
        func placed(_ name: String, _ second: Double) -> SnapshotMoment {
            SnapshotMoment(name: name, local: second, at: MotionMomentTimes.time(of: second, in: piece),
                           shown: MotionMomentTimes.shows(second, in: piece, epsilon: 0.0005))
        }
        return SnapshotShot(id: id, track: track, start: start, end: end, sourceStart: source, page: "motion:\(page)", movie: movie,
                            environment: environment, moments: moments?.map { placed($0.0, $0.1) }, hit: hit.map { placed("hit", $0) },
                            method: method, composite: composite, movieDigest: digest)
    }

    /// The timeline: the shot's pieces on V2, an effect "fx" on A1 at `fx`, and whatever else is given.
    static func timeline(_ shots: [SnapshotShot], fx: Double? = 3, ties: [SnapshotTie] = [], items: [SnapshotItem] = [],
                         subtitles: [SnapshotCue] = [], v1: [SnapshotPiece] = [], voices: [SnapshotVoice] = [],
                         linkage: Bool? = true) -> EditSnapshot {
        var tracks = [Fixture.picture(v1),
                      Fixture.picture(shots.map { Fixture.piece($0.id, $0.page, $0.start, $0.end, source: $0.sourceStart) }, lane: "v2", name: "V2")]
        if let fx { tracks.append(Fixture.sound([Fixture.piece("fx", "boom", fx, fx + 0.5, source: 0, audioOnly: true)], lane: "a1", name: "A1")) }
        var snapshot = Fixture.snapshot(tracks, items: items, subtitles: subtitles)
        snapshot.shots = shots
        snapshot.ties = ties
        snapshot.voices = voices
        snapshot.linkage = linkage
        return snapshot
    }

    static func tie(_ item: String = "fx", kind: String = "clip", shot: String = "S", moment: String = "land", offset: Double = 0,
                    anchor: Double?, start: Double, end: Double, source: Double = 0, voice: Bool = false,
                    followers: [SnapshotFollower] = []) -> SnapshotTie {
        SnapshotTie(item: item, kind: kind, shot: shot, moment: moment, offset: offset, anchor: anchor.map { source + $0 - start },
                    anchorAt: anchor, start: start, end: end, voice: voice, followers: followers)
    }

    static func receipt(_ before: EditSnapshot, _ after: EditSnapshot) -> EditReceipt {
        EditReceipt.make(diff: Fixture.diff(before, after), cuts: [], words: WordRevision(revision: "none", assets: [:]))
    }

    static func json(_ receipt: EditReceipt) -> [String: Any] {
        (try? receipt.json()).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}
