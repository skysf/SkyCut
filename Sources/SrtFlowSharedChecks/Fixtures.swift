import Foundation
import SrtFlowShared

// Building snapshots for the checks: a piece, a track, a snapshot, a V1 clip with its own sound, in one call each.

enum Fixture {
    static let tolerances = EditTolerances(epsilon: 0.0005, replacementSlack: 0.05)

    static func piece(_ id: String, _ asset: String, _ start: Double, _ end: Double, source: Double, speed: Double = 1,
                      settings: String = "s", head: SnapshotEdge = .hard, tail: SnapshotEdge = .hard, link: String? = nil,
                      level: Double = 1, audioOnly: Bool = false, own: SourceSpan? = nil, file: String? = nil,
                      frameRate: Double? = nil, proven: Bool = true, role: String? = nil, mediaEnd: Double? = nil) -> SnapshotPiece {
        SnapshotPiece(id: id, asset: asset, assetProven: proven, file: file ?? "/media/\(asset).mov", start: start, end: end,
                      sourceStart: source, speed: speed, settings: settings, head: head, tail: tail, link: link, level: level,
                      isAudioOnly: audioOnly, frameRate: frameRate, ownSource: own, role: role, mediaEnd: mediaEnd)
    }

    static func picture(_ pieces: [SnapshotPiece], lane: String = "main", name: String = "V1") -> SnapshotTrack {
        SnapshotTrack(kind: .picture, lane: lane, name: name, seam: SeamRule(tolerance: 0.01, inclusive: true), pieces: pieces)
    }

    static func sound(_ pieces: [SnapshotPiece], lane: String = "main", name: String = "V1") -> SnapshotTrack {
        SnapshotTrack(kind: .sound, lane: lane, name: name, seam: lane == "main" ? SeamRule(tolerance: 0.01, inclusive: false) : .touching,
                      pieces: pieces)
    }

    static func snapshot(_ tracks: [SnapshotTrack], master: Double = 1, lanes: [SnapshotLane]? = nil, canvas: String = "16:9",
                         frameRate: Double = 30, ending: Double = 0, items: [SnapshotItem] = [],
                         subtitles: [SnapshotCue] = []) -> EditSnapshot {
        let length = max(ending, tracks.flatMap(\.pieces).map(\.end).max() ?? 0)
        let names = lanes ?? uniqueLanes(tracks)
        return EditSnapshot(
            output: SnapshotOutput(canvas: canvas, frameRate: frameRate, length: length, ending: ending, masterVolume: master, lanes: names),
            tracks: tracks, subtitles: subtitles, items: items
        )
    }

    private static func uniqueLanes(_ tracks: [SnapshotTrack]) -> [SnapshotLane] {
        var seen: Set<String> = []
        return tracks.compactMap { track in seen.insert(track.lane).inserted ? SnapshotLane(lane: track.lane, name: track.name) : nil }
    }

    /// V1 clips with their own sound: each tuple (id, asset, start, end, source) shows on picture:main and plays on sound:main.
    static func talkingHead(_ clips: [(String, String, Double, Double, Double)], level: Double = 1) -> [SnapshotTrack] {
        let pictures = clips.map { piece($0.0, $0.1, $0.2, $0.3, source: $0.4) }
        let sounds = clips.map { piece($0.0, $0.1, $0.2, $0.3, source: $0.4, level: level) }
        return [picture(pictures), sound(sounds)]
    }

    static func diff(_ before: EditSnapshot, _ after: EditSnapshot) -> EditDiff {
        EditDiff.make(before: before, after: after, tolerances: tolerances)
    }
}
