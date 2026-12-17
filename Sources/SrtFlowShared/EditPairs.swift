import Foundation

// MARK: - Pictures and their own sound: still in step, or replaced (docs/plans/2026-12-17-edit-receipt.md section 4.3)
//
// What it covers: the pairs found before the round, on the "before" runs: a picture and its own sound under linkage rule 13
// (an audio-only run of the same asset in the same link group, same speed, anchors within the epsilon), and a picture with
// an audio-only run of another file in its link group (a screen recording's mic). Each pair is then followed to its
// descendants after the round (runs of the same asset over the same source, whatever their ids), so a pair that drifted is
// still recognised. Drift: the offset between the two (how late the sound is, timeline seconds) changed by more than the
// epsilon, or the speed ratio changed. A J/L cut moves an edge and keeps the mapping: no drift. Descendant pairs that
// disagree are "unverified".
// Replaced sound: a picture whose own sound was heard before and is not now, while an audio-only run of another file in its
// link group plays there (a voice change lands so): "needs a look", or "unverified" when the replacement does not cover
// the span within the slack (a voice that starts 100 ms early, a stem that covers only part).
// What it doesn't: how runs are matched (EditRunMatch), words (EditWords).

/// A pair whose picture and sound no longer play in step, or cannot be told.
public struct SyncFinding: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case drift, unverified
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

    public static func check(_ diff: EditDiff) -> PairFindings {
        let epsilon = diff.tolerances.epsilon
        let picturesBefore = located(diff, .picture, before: true), soundsBefore = located(diff, .sound, before: true)
        let picturesAfter = located(diff, .picture, before: false), soundsAfter = located(diff, .sound, before: false)
        var findings = PairFindings(sync: [], replaced: [], unsettled: [])
        for picture in picturesBefore where !picture.run.isAudioOnly {
            for sound in soundsBefore where sound.run.isAudioOnly && paired(picture.run, sound.run, epsilon: epsilon) {
                follow(picture.run, sound.run, pictures: picturesAfter, sounds: soundsAfter, epsilon: epsilon, into: &findings)
            }
        }
        findings.replaced = replacedSounds(diff, picturesBefore: picturesBefore, soundsBefore: soundsBefore,
                                           picturesAfter: picturesAfter, soundsAfter: soundsAfter)
        return findings
    }

    static func located(_ diff: EditDiff, _ kind: SnapshotTrack.Kind, before: Bool) -> [Located] {
        diff.tracks.filter { $0.kind == kind }.flatMap { track in
            (before ? track.before : track.after).enumerated().map { Located(track: track, index: $0.offset, run: $0.element) }
        }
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

    /// The runs after the round that hold some of this run's source (same asset, same kind of media, overlapping source).
    static func descendants(of run: EditRun, in candidates: [Located]) -> [Located] {
        candidates.filter { other in
            other.run.asset == run.asset && other.run.isAudioOnly == run.isAudioOnly
                && other.run.sourceStart < run.sourceEnd && run.sourceStart < other.run.sourceEnd
        }
    }

    /// One pair followed: every overlapping descendant pair is compared with the offset and speed ratio before.
    static func follow(_ picture: EditRun, _ sound: EditRun, pictures: [Located], sounds: [Located], epsilon: Double,
                       into findings: inout PairFindings) {
        let was = offset(picture, sound), ratio = sound.speed / picture.speed
        let newPictures = descendants(of: picture, in: pictures).filter(\.run.isActive)
        let newSounds = descendants(of: sound, in: sounds).filter(\.run.isActive)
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
}

extension EditPairs {
    /// Pictures whose own sound was heard before and is not now, where another file's sound in their link group plays.
    static func replacedSounds(_ diff: EditDiff, picturesBefore: [Located], soundsBefore: [Located], picturesAfter: [Located],
                               soundsAfter: [Located]) -> [ReplacedSound] {
        let epsilon = diff.tolerances.epsilon, slack = diff.tolerances.replacementSlack
        var result: [ReplacedSound] = []
        for picture in picturesBefore where !picture.run.isAudioOnly && picture.run.isActive {
            guard ownSound(of: picture, in: soundsBefore, epsilon: epsilon) != nil else { continue }
            for descendant in descendants(of: picture.run, in: picturesAfter) where descendant.run.isActive {
                let span = SourceSpan(start: descendant.run.start, end: descendant.run.end)
                if let own = ownSound(of: descendant, in: soundsAfter, epsilon: epsilon), own.start <= span.start + slack,
                   own.end >= span.end - slack { continue }
                let others = soundsAfter.filter { sound in
                    sound.run.isAudioOnly && sound.run.isActive && sound.run.asset != descendant.run.asset
                        && !Set(sound.run.links).isDisjoint(with: descendant.run.links) && overlap(sound.run, descendant.run) != nil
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
    static func ownSound(of picture: Located, in sounds: [Located], epsilon: Double) -> SourceSpan? {
        let heard = sounds.filter { sound in
            guard sound.run.isActive, overlap(sound.run, picture.run) != nil else { return false }
            if sound.track.lane == picture.track.lane, !sound.run.isAudioOnly { return sound.run.sharesPiece(with: picture.run) }
            return sound.run.isAudioOnly && sound.run.asset == picture.run.asset && !Set(sound.run.links).isDisjoint(with: picture.run.links)
                && sound.run.speed == picture.run.speed && abs(sound.run.anchor - picture.run.anchor) <= epsilon
        }
        guard let start = heard.map(\.run.start).min(), let end = heard.map(\.run.end).max() else { return nil }
        return SourceSpan(start: max(start, picture.run.start), end: min(end, picture.run.end))
    }
}
