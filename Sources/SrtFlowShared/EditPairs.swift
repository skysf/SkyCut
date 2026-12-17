import Foundation

// MARK: - Pictures and their own sound: still in step, or replaced (docs/plans/2026-12-17-edit-receipt.md section 4.3)
//
// What it covers: the pairs found before the round, on the "before" runs: a picture and its own sound under linkage rule 13
// (an audio-only run of the same asset in the same link group, same speed, anchors within the epsilon), and a picture with
// an audio-only run of another file in its link group (a screen recording's mic). Each run of a pair is followed to what it
// lives on in after the round: first by lineage (the run matched to it, or moved to another lane, and runs keeping one of its
// clips), then runs of the same asset over the same source that no other run lives on in (a split's new half, a copy). So
// a repeated take doesn't stand in for the one that moved, and a pair that drifted is still recognised. Drift: the offset
// between the two (how late the sound is, timeline seconds) changed by more than the epsilon, or the speed ratio changed.
// A J/L cut moves an edge and keeps the mapping: no drift. Descendant pairs that disagree are "unverified"; a pair whose
// picture and sound live on but are no longer linked to each other (linked to other partners, or to none) is "unlinked".
// Replaced sound: a picture whose own sound was heard before and is not now, while an audio-only run of another file in its
// link group plays there (a voice change lands so): "needs a look", or "unverified" when the replacement does not cover
// the span within the slack (a voice that starts 100 ms early, a stem that covers only part).
// What it doesn't: how runs are matched (EditRunMatch), words (EditWords).

/// A pair whose picture and sound no longer play in step, or cannot be told.
public struct SyncFinding: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case drift, unverified, unlinked
    }

    public var status: Status
    /// The clips after the round (the picture's and the sound's).
    public var picture: String
    public var sound: String
    /// Timeline seconds after the round where the two overlap.
    public var at: SourceSpan
    /// How late the sound was (+) or early (−) against its picture before, and is now, in timeline seconds.
    public var offsetBefore: Double
    public var offsetAfter: Double?
    public var speedChanged: Bool
    public var why: String
}

/// A picture that had its own sound and now plays another file's sound: its lips need a person's look.
public struct ReplacedSound: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case needsLook = "needs_look"
        case unverified
    }

    public var status: Status
    public var picture: String
    /// The other files' clips heard over it.
    public var sounds: [String]
    /// Timeline seconds after the round where its own sound is no longer heard.
    public var at: SourceSpan
    public var why: String
}

/// What `EditPairs.check` found.
public struct PairFindings: Equatable, Sendable {
    public var sync: [SyncFinding]
    public var replaced: [ReplacedSound]
    /// Run positions (track id, index after) whose pair drifted or can't be told: never counted as unchanged.
    public var unsettled: Set<String>
}

public enum EditPairs {
    /// A run on one side, addressed by its track and index.
    struct Located {
        let track: EditTrackDiff
        let index: Int
        let run: EditRun
        var key: String { "\(track.track)#\(index)" }
    }

    /// One side's runs, indexed: pictures and sounds by asset, sounds by link group and by clip, every run by its key.
    struct Side {
        let pictures: [Located]
        let picturesByAsset: [String: [Located]]
        let soundsByAsset: [String: [Located]]
        let soundsByLink: [String: [Located]]
        let soundsByClip: [String: [Located]]
        let byKey: [String: Located]

        init(_ diff: EditDiff, before: Bool) {
            func located(_ kind: SnapshotTrack.Kind) -> [Located] {
                diff.tracks.filter { $0.kind == kind }.flatMap { track in
                    (before ? track.before : track.after).enumerated().map { Located(track: track, index: $0.offset, run: $0.element) }
                }
            }
            pictures = located(.picture)
            let sounds = located(.sound)
            picturesByAsset = Dictionary(grouping: pictures, by: \.run.asset)
            soundsByAsset = Dictionary(grouping: sounds, by: \.run.asset)
            var byLink: [String: [Located]] = [:], byClip: [String: [Located]] = [:]
            for sound in sounds {
                for link in sound.run.links { byLink[link, default: []].append(sound) }
                for clip in sound.run.pieces { byClip[clip, default: []].append(sound) }
            }
            soundsByLink = byLink
            soundsByClip = byClip
            byKey = Dictionary((pictures + sounds).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        }

        /// The sounds in any of these link groups, each once.
        func sounds(linkedTo links: [String]) -> [Located] {
            var seen: Set<String> = []
            return links.flatMap { soundsByLink[$0] ?? [] }.filter { seen.insert($0.key).inserted }
        }
    }

    /// What each run before the round (key "track#index") lives on in after it, by lineage: the runs keeping one of its
    /// clips on a track of the same kind (the strongest identity: a repeated take never shares a clip); without those, the
    /// run matched to it (unchanged, reordered, changed, moved to another lane). `claimed`: every run after that some run
    /// before lives on in this way.
    struct Lineage {
        let descendants: [String: Set<String>]
        let claimed: Set<String>

        init(_ diff: EditDiff) {
            var matched: [String: Set<String>] = [:], kept: [String: Set<String>] = [:]
            var byClip: [String: [String]] = [:]
            for track in diff.tracks {
                for pair in track.unchanged + track.reordered { matched["\(track.track)#\(pair.before)", default: []].insert("\(track.track)#\(pair.after)") }
                for change in track.changed { matched["\(track.track)#\(change.before)", default: []].insert("\(track.track)#\(change.after)") }
                for (index, run) in track.after.enumerated() {
                    for clip in run.pieces { byClip["\(track.kind.rawValue):\(clip)", default: []].append("\(track.track)#\(index)") }
                }
            }
            for move in diff.crossMoves { matched["\(move.beforeTrack)#\(move.before)", default: []].insert("\(move.afterTrack)#\(move.after)") }
            for track in diff.tracks {
                for (index, run) in track.before.enumerated() {
                    for clip in run.pieces {
                        for key in byClip["\(track.kind.rawValue):\(clip)"] ?? [] { kept["\(track.track)#\(index)", default: []].insert(key) }
                    }
                }
            }
            descendants = matched.merging(kept) { _, keeping in keeping }
            claimed = Set(descendants.values.flatMap { $0 })
        }
    }

    public static func check(_ diff: EditDiff) -> PairFindings {
        let epsilon = diff.tolerances.epsilon
        let before = Side(diff, before: true), after = Side(diff, before: false), lineage = Lineage(diff)
        var findings = PairFindings(sync: [], replaced: [], unsettled: [])
        for picture in before.pictures where !picture.run.isAudioOnly {
            for sound in before.sounds(linkedTo: picture.run.links)
            where sound.run.isAudioOnly && paired(picture.run, sound.run, epsilon: epsilon) {
                follow(picture, sound, in: after, lineage: lineage, epsilon: epsilon, into: &findings)
            }
        }
        findings.replaced = replacedSounds(diff, before: before, after: after, lineage: lineage)
        return findings
    }

    /// A pair before the round: same link group, overlapping on the timeline; for the same asset also rule 13's mapping.
    static func paired(_ picture: EditRun, _ sound: EditRun, epsilon: Double) -> Bool {
        guard !Set(picture.links).isDisjoint(with: sound.links), overlap(picture, sound) != nil else { return false }
        guard picture.asset == sound.asset else { return true }
        return picture.speed == sound.speed && abs(picture.anchor - sound.anchor) <= epsilon
    }

    /// How late the sound plays against its picture (timeline seconds): the two anchors' difference.
    static func offset(_ picture: EditRun, _ sound: EditRun) -> Double { sound.anchor - picture.anchor }

    static func overlap(_ first: EditRun, _ second: EditRun) -> SourceSpan? {
        let span = SourceSpan(start: max(first.start, second.start), end: min(first.end, second.end))
        return span.end > span.start ? span : nil
    }

    /// What a run before the round lives on in after it: its lineage first, then runs of the same asset and kind of media
    /// over some of its source that no run before lives on in (a split's new half, a copy). Another run's descendant (a
    /// repeated take that stayed) never stands in for this one.
    static func descendants(of run: Located, in sameAsset: [Located]?, after: Side, lineage: Lineage) -> [Located] {
        let own = lineage.descendants[run.key] ?? []
        let lineal = own.compactMap { after.byKey[$0] }.filter { $0.run.asset == run.run.asset && $0.run.isAudioOnly == run.run.isAudioOnly }
        let unclaimed = (sameAsset ?? []).filter { other in
            !lineage.claimed.contains(other.key) && other.run.isAudioOnly == run.run.isAudioOnly
                && other.run.sourceStart < run.run.sourceEnd && run.run.sourceStart < other.run.sourceEnd
        }
        return lineal + unclaimed
    }

    /// One pair followed: every overlapping descendant pair is compared with the offset and speed ratio before.
    static func follow(_ pictureRun: Located, _ soundRun: Located, in after: Side, lineage: Lineage, epsilon: Double,
                       into findings: inout PairFindings) {
        let picture = pictureRun.run, sound = soundRun.run
        let was = offset(picture, sound), ratio = sound.speed / picture.speed
        let newPictures = descendants(of: pictureRun, in: after.picturesByAsset[picture.asset], after: after, lineage: lineage)
            .filter(\.run.isActive)
        let newSounds = descendants(of: soundRun, in: after.soundsByAsset[sound.asset], after: after, lineage: lineage)
            .filter(\.run.isActive)
        unlinked(pictureRun, soundRun, after: after, lineage: lineage, was: was, into: &findings)
        var couples = newPictures.flatMap { newPicture in
            newSounds.compactMap { newSound -> (Located, Located, SourceSpan)? in
                overlap(newPicture.run, newSound.run).map { (newPicture, newSound, $0) }
            }
        }
        // Moved so far apart that they no longer overlap: still the one pair when each has one descendant.
        if couples.isEmpty, newPictures.count == 1, newSounds.count == 1 {
            couples = [(newPictures[0], newSounds[0], SourceSpan(start: newPictures[0].run.start, end: newPictures[0].run.end))]
        }
        guard !couples.isEmpty else { return }
        let offsets = couples.map { offset($0.0.run, $0.1.run) }
        if let lowest = offsets.min(), let highest = offsets.max(), highest - lowest > epsilon {
            for couple in couples where abs(offset(couple.0.run, couple.1.run) - was) > epsilon {
                findings.unsettled.formUnion([couple.0.key, couple.1.key])
                findings.sync.append(SyncFinding(
                    status: .unverified, picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], at: couple.2,
                    offsetBefore: was, offsetAfter: nil, speedChanged: false,
                    why: "this picture and its sound are each used more than once now, at different offsets: which plays with which can't be told"
                ))
            }
            return
        }
        for couple in couples {
            let now = offset(couple.0.run, couple.1.run)
            let speedChanged = abs(couple.1.run.speed / couple.0.run.speed - ratio) > 1e-9
            guard abs(now - was) > epsilon || speedChanged else { continue }
            findings.unsettled.formUnion([couple.0.key, couple.1.key])
            findings.sync.append(SyncFinding(
                status: .drift, picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], at: couple.2,
                offsetBefore: was, offsetAfter: now, speedChanged: speedChanged,
                why: speedChanged ? "the picture and its sound now play at different speeds"
                    : "the sound now plays \(Int((abs(now - was) * 1000).rounded())) ms \(now > was ? "later" : "earlier") against its picture than before"
            ))
        }
    }

    /// A pair whose picture and sound both live on (by lineage, one run each) but no longer share a link group: moving one
    /// no longer moves the other, though both may still play in step (partners swapped between two repeats, or unlinked).
    static func unlinked(_ picture: Located, _ sound: Located, after: Side, lineage: Lineage, was: Double, into findings: inout PairFindings) {
        let pictures = (lineage.descendants[picture.key] ?? []).compactMap { after.byKey[$0] }.filter { !$0.run.isAudioOnly }
        let sounds = (lineage.descendants[sound.key] ?? []).compactMap { after.byKey[$0] }.filter(\.run.isAudioOnly)
        guard pictures.count == 1, sounds.count == 1, Set(pictures[0].run.links).isDisjoint(with: sounds[0].run.links) else { return }
        let now = offset(pictures[0].run, sounds[0].run)
        findings.unsettled.formUnion([pictures[0].key, sounds[0].key])
        findings.sync.append(SyncFinding(
            status: .unlinked, picture: pictures[0].run.pieces[0], sound: sounds[0].run.pieces[0],
            at: overlap(pictures[0].run, sounds[0].run) ?? SourceSpan(start: pictures[0].run.start, end: pictures[0].run.end),
            offsetBefore: was, offsetAfter: now, speedChanged: false,
            why: "this picture and its own sound are no longer linked to each other: moving one no longer moves the other"
        ))
    }

    /// Pictures whose own sound was heard before and is not now, where another file's sound in their link group plays.
    static func replacedSounds(_ diff: EditDiff, before: Side, after: Side, lineage: Lineage) -> [ReplacedSound] {
        let epsilon = diff.tolerances.epsilon, slack = diff.tolerances.replacementSlack
        var result: [ReplacedSound] = []
        for picture in before.pictures where !picture.run.isAudioOnly && picture.run.isActive {
            guard ownSound(of: picture, in: before, epsilon: epsilon) != nil else { continue }
            for descendant in descendants(of: picture, in: after.picturesByAsset[picture.run.asset], after: after, lineage: lineage)
            where descendant.run.isActive {
                let span = SourceSpan(start: descendant.run.start, end: descendant.run.end)
                if let own = ownSound(of: descendant, in: after, epsilon: epsilon), own.start <= span.start + slack,
                   own.end >= span.end - slack { continue }
                let others = after.sounds(linkedTo: descendant.run.links).filter { sound in
                    sound.run.isAudioOnly && sound.run.isActive && sound.run.asset != descendant.run.asset
                        && overlap(sound.run, descendant.run) != nil
                }
                guard !others.isEmpty else { continue }
                let covers = others.allSatisfy { abs($0.run.start - span.start) <= slack && abs($0.run.end - span.end) <= slack }
                result.append(ReplacedSound(
                    status: covers ? .needsLook : .unverified, picture: descendant.run.pieces[0],
                    sounds: others.map { $0.run.pieces[0] }, at: span,
                    why: covers ? "its own sound is no longer heard; another file's sound plays over it (a voice change): check the lips"
                        : "its own sound is no longer heard; another file's sound plays over part of it or starts or ends elsewhere"
                ))
            }
        }
        return result
    }

    /// Where this picture's own sound is heard: its embedded sound (the same clip on its lane's sound track) or its separated
    /// sound (rule 13), as one stretch of timeline; nil when neither is heard.
    static func ownSound(of picture: Located, in side: Side, epsilon: Double) -> SourceSpan? {
        let embedded = picture.run.pieces.flatMap { side.soundsByClip[$0] ?? [] }
            .filter { $0.track.lane == picture.track.lane && !$0.run.isAudioOnly }
        let separated = side.sounds(linkedTo: picture.run.links).filter { sound in
            sound.run.isAudioOnly && sound.run.asset == picture.run.asset && sound.run.speed == picture.run.speed
                && abs(sound.run.anchor - picture.run.anchor) <= epsilon
        }
        let heard = (embedded + separated).filter { $0.run.isActive && overlap($0.run, picture.run) != nil }
        guard let start = heard.map(\.run.start).min(), let end = heard.map(\.run.end).max() else { return nil }
        return SourceSpan(start: max(start, picture.run.start), end: min(end, picture.run.end))
    }
}
