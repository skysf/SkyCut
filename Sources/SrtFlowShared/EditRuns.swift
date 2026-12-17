import Foundation

// MARK: - Runs: one stretch of one asset on one track (docs/plans/2026-12-17-edit-receipt.md section 4.1)
//
// What it covers: joining a track's pieces into runs. Pieces join only when they are continuous on both axes (timeline and
// source, within the epsilon), have the same asset, speed and settings, are both heard (or both shown), meet at a neutral
// edge (no fade or transition at the join), and have the same link relations. So a split that changes nothing is no change,
// and a split that adds a fade at the join is one (an entrance or exit animation sits at its end like a fade, so a split leaves
// it there). A link relation is what a clip is linked to (pictures, sounds), never the
// raw group id: splits mint new ones.
// What it doesn't: matching before with after (EditRunMatch), what the relation means for pairs (EditPairs).

/// One stretch of one asset on one track.
public struct EditRun: Equatable, Sendable {
    /// The track's id (`SnapshotTrack.id`) and lane.
    public var track: String
    public var lane: String
    /// The clips it is made of, in timeline order.
    public var pieces: [String]
    public var asset: String
    public var assetProven: Bool
    public var file: String
    public var start: Double
    public var end: Double
    public var sourceStart: Double
    public var speed: Double
    public var settings: String
    public var head: SnapshotEdge
    public var tail: SnapshotEdge
    /// What its clips are linked to: "picture" or "sound" for each other clip of the group, sorted.
    public var relation: [String]
    /// The raw link groups of its clips (pairs are found by group, then followed by matching).
    public var links: [String]
    public var level: Double
    public var isAudioOnly: Bool
    public var frameRate: Double?
    /// The clips' own source window as the person set it (before transition handles widen it): its first clip's start and
    /// its last clip's end.
    public var ownSourceStart: Double
    public var ownSourceEnd: Double
    /// Its first clip's sound role (`SnapshotPiece.role`) and how long its media is (`SnapshotPiece.mediaEnd`).
    public var role: String?
    public var mediaEnd: Double?

    /// Music, effects, ambience and objects carry no words; everything else (a voice, a camera's sound, a file nobody
    /// named) may.
    public var mayCarryWords: Bool { !Self.wordless(role) }
    static func wordless(_ role: String?) -> Bool { ["music", "effects", "ambience", "object"].contains(role ?? "") }

    public var duration: Double { end - start }
    public var sourceEnd: Double { sourceStart + duration * speed }
    /// Heard (sound) or shown (picture).
    public var isActive: Bool { level > 0 }

    /// Media second → timeline second, by this run's own mapping.
    public func timelineTime(atSource source: Double) -> Double { start + (source - sourceStart) / max(speed, 1e-9) }
    /// Timeline second → media second.
    public func sourceTime(atTimeline time: Double) -> Double { sourceStart + (time - start) * speed }
    /// The timeline second the media's own 0 s would be at: two runs of one asset are in step when their anchors agree.
    public var anchor: Double { timelineTime(atSource: 0) }

    /// The same content: asset, source range (within `epsilon`), speed, settings, edges, relation, and heard or shown. Where it
    /// sits on the timeline is not part of it, and neither is how loud beyond heard or not: a clip's own volume is in its
    /// settings, a fader or the master in the output properties (one change there is not every run changed).
    public func sameContent(as other: EditRun, epsilon: Double) -> Bool {
        asset == other.asset && abs(sourceStart - other.sourceStart) <= epsilon && abs(sourceEnd - other.sourceEnd) <= epsilon
            && speed == other.speed && settings == other.settings && head == other.head && tail == other.tail
            && relation == other.relation && isActive == other.isActive && isAudioOnly == other.isAudioOnly
    }

    /// Everything of `sameContent` that is compared exactly: runs with different keys are never the same content.
    var contentKey: String {
        [asset, settings, String(speed), String(head.fade), String(head.transition), head.kind, head.effect, String(tail.fade),
         String(tail.transition), tail.kind, tail.effect, relation.joined(separator: ","), isActive ? "on" : "off",
         isAudioOnly ? "a" : "v"].joined(separator: "|")
    }

    /// Shares a clip with `other` (a surviving clip id).
    public func sharesPiece(with other: EditRun) -> Bool { !Set(pieces).isDisjoint(with: other.pieces) }
}

public enum EditRuns {
    /// Every track's runs, by track id, each in timeline order.
    public static func build(_ snapshot: EditSnapshot, epsilon: Double) -> [String: [EditRun]] {
        let relations = Self.relations(in: snapshot)
        var result: [String: [EditRun]] = [:]
        for track in snapshot.tracks {
            result[track.id] = runs(of: track, relations: relations, epsilon: epsilon)
        }
        return result
    }

    /// For each clip, what the other clips in its link group are ("picture" or "sound" each, sorted). Not their lanes: a sound
    /// that a cut moved to another audio lane is still the same relation, and a split's new group id is no change either.
    static func relations(in snapshot: EditSnapshot) -> [String: [String]] {
        var kindOf: [String: String] = [:]
        var members: [String: Set<String>] = [:]
        for track in snapshot.tracks {
            for piece in track.pieces {
                kindOf[piece.id] = piece.isAudioOnly ? "sound" : "picture"
                if let link = piece.link { members[link, default: []].insert(piece.id) }
            }
        }
        var result: [String: [String]] = [:]
        for (_, clips) in members {
            for clip in clips {
                result[clip] = clips.filter { $0 != clip }.compactMap { kindOf[$0] }.sorted()
            }
        }
        return result
    }

    /// One track's runs: pieces in timeline order, joined where nothing marks the join.
    static func runs(of track: SnapshotTrack, relations: [String: [String]], epsilon: Double) -> [EditRun] {
        let ordered = track.pieces.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        var runs: [EditRun] = []
        for piece in ordered {
            let relation = relations[piece.id] ?? []
            if var last = runs.last, joins(last, piece, relation: relation, epsilon: epsilon) {
                last.pieces.append(piece.id)
                last.end = piece.end
                last.tail = piece.tail
                last.ownSourceEnd = piece.ownSourceEnd
                if let link = piece.link, !last.links.contains(link) { last.links.append(link) }
                runs[runs.count - 1] = last
            } else {
                runs.append(EditRun(
                    track: track.id, lane: track.lane, pieces: [piece.id], asset: piece.asset, assetProven: piece.assetProven,
                    file: piece.file, start: piece.start, end: piece.end, sourceStart: piece.sourceStart, speed: piece.speed,
                    settings: piece.settings, head: piece.head, tail: piece.tail, relation: relation,
                    links: piece.link.map { [$0] } ?? [], level: piece.level, isAudioOnly: piece.isAudioOnly,
                    frameRate: piece.frameRate, ownSourceStart: piece.ownSourceStart, ownSourceEnd: piece.ownSourceEnd,
                    role: piece.role, mediaEnd: piece.mediaEnd
                ))
            }
        }
        return runs
    }

    /// Whether `piece` continues `run` as one stretch.
    static func joins(_ run: EditRun, _ piece: SnapshotPiece, relation: [String], epsilon: Double) -> Bool {
        run.assetProven && piece.assetProven && run.asset == piece.asset && abs(run.speed - piece.speed) < 1e-9
            && run.settings == piece.settings && run.isActive == (piece.level > 0) && run.isAudioOnly == piece.isAudioOnly
            && run.relation == relation && run.tail.isNeutral && piece.head.isNeutral
            && abs(piece.start - run.end) <= epsilon && abs(piece.sourceStart - run.sourceEnd) <= epsilon
    }
}
