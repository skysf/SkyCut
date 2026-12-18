import Foundation

// MARK: - Pictures and their own sound: still in step, or replaced (docs/plans/2026-12-17-edit-receipt.md section 4.3)
//
// What it covers: the pairs found before the round, on the "before" runs: a picture and its own sound under linkage rule 13
// (an audio-only run of the same asset in the same link group, same speed, anchors within the epsilon), and a picture with
// an audio-only run of another file in its link group (a screen recording's mic). Each pair is followed piece by piece: every
// run its picture lives on in against every run its sound lives on in (their lineage, EditLineage, each only with runs of
// its clips' link groups before the round where known, and the new runs of the same media no run before keeps, which count
// only with what they are linked to), over the media both play, placed where it was before the round; so neither a run that
// stayed, a repeated take, a copy laid in its place nor the next pair of the same take stands in for one that moved.
// Drift: the offset between the two (how late the sound is, timeline seconds) changed by more than the epsilon, or the
// speed ratio changed. A J/L cut moves an edge and keeps the mapping: no drift. A pair the "before" holds out of step, known
// in step at another offset (PairInStep: a read found it drifted, a resync put it back), is judged by that one: put back is
// in step, left as it was is nothing new (acceptance 13.5 item 1: never a fix offered back). New runs that disagree, and a run left
// with no counterpart while the other side still plays, are "unverified"; a picture clip and the sound clip it was linked
// to, both still there, no longer in one link group are "unlinked" (clip by clip: joined pieces can swap partners inside
// unchanged runs).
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
    /// The offset the pair is in step at, where SkyCut knows one other than `offsetBefore` (PairInStep): what its resync puts
    /// back. Not in the JSON, whose `offset_before` and why say what the "before" held (Codex CXRCPT10 finding 3).
    public var inStepOffset: Double? = nil

    private enum CodingKeys: String, CodingKey {
        case status, picture, sound, at, offsetBefore, offsetAfter, speedChanged, why
    }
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

/// A picture and a linked sound of another file known to play in step at `offset` (EditPairs.offset): a drift's offset before,
/// or the one a resync put back. Such a pair has no offset of its own, so a read whose "before" holds it drifted judges it
/// by this one: put back (undone, fixed) is in step, never drift to slide back (acceptance 13.5 item 1).
public struct PairInStep: Codable, Equatable, Sendable {
    public var picture: String
    public var sound: String
    /// The media both play and how fast the sound runs against the picture: the offset holds only for them (a file replaced
    /// under the same clip has a mapping of its own: Codex CXRCPT10 finding 2).
    public var pictureAsset: String
    public var soundAsset: String
    public var ratio: Double
    public var offset: Double

    public init(picture: String, sound: String, pictureAsset: String, soundAsset: String, ratio: Double, offset: Double) {
        self.picture = picture
        self.sound = sound
        self.pictureAsset = pictureAsset
        self.soundAsset = soundAsset
        self.ratio = ratio
        self.offset = offset
    }

    /// Whether it is about a pair of these runs: their clips playing their media (at whatever speed mapping).
    func plays(_ picture: EditRun, _ sound: EditRun) -> Bool {
        picture.pieces.contains(self.picture) && sound.pieces.contains(self.sound) && picture.asset == pictureAsset
            && sound.asset == soundAsset
    }

    /// `known` with `found` noted in, a pair's newest offset winning. A pair is its clips with their media and speed mapping:
    /// the same clips playing another file are another pair, kept apart (a file replaced under a clip).
    public static func merged(_ known: [PairInStep], _ found: [PairInStep]) -> [PairInStep] {
        known.filter { old in !found.contains { $0.samePair(as: old) } } + found
    }

    func samePair(as other: PairInStep) -> Bool {
        picture == other.picture && sound == other.sound && pictureAsset == other.pictureAsset && soundAsset == other.soundAsset
            && abs(ratio - other.ratio) <= 1e-9
    }
}

/// What `EditPairs.check` found.
public struct PairFindings: Equatable, Sendable {
    public var sync: [SyncFinding]
    public var replaced: [ReplacedSound]
    /// Run positions (track id, index after) whose pair drifted or can't be told: never counted as unchanged.
    public var unsettled: Set<String>
    /// What the reads after judge pairs by: each pair found drifted at the offset it was in step at, and each pair known in step
    /// elsewhere and still as the "before" held it, under the clips it lives on in now (a split since makes new ones).
    public var inStep: [PairInStep] = []
}

public enum EditPairs {
    /// A run on one side, addressed by its track and index.
    struct Located {
        let track: EditTrackDiff
        let index: Int
        let run: EditRun
        var key: String { "\(track.track)#\(index)" }
    }

    /// One side's runs, indexed: pictures and sounds by asset, sounds by link group and by clip, every run by its key; and
    /// each clip's own link group and run ("picture:<id>" / "sound:<id>": two joined pieces can have different partners).
    struct Side {
        let pictures: [Located]
        let picturesByAsset: [String: [Located]]
        let soundsByAsset: [String: [Located]]
        let soundsByLink: [String: [Located]]
        let soundsByClip: [String: [Located]]
        let byKey: [String: Located]
        let pieceLinks: [String: String]
        let runOfPiece: [String: Located]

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
            var links: [String: String] = [:], runs: [String: Located] = [:]
            for track in (before ? diff.before : diff.after).tracks {
                for piece in track.pieces { if let link = piece.link { links["\(track.kind.rawValue):\(piece.id)"] = link } }
            }
            for located in pictures + sounds {
                for clip in located.run.pieces { runs["\(located.track.kind.rawValue):\(clip)"] = located }
            }
            pieceLinks = links
            runOfPiece = runs
        }

        /// The sounds in any of these link groups, each once.
        func sounds(linkedTo links: [String]) -> [Located] {
            var seen: Set<String> = []
            return links.flatMap { soundsByLink[$0] ?? [] }.filter { seen.insert($0.key).inserted }
        }
    }

    public static func check(_ diff: EditDiff) -> PairFindings {
        let epsilon = diff.tolerances.epsilon
        let before = Side(diff, before: true), after = Side(diff, before: false), lineage = EditLineage(diff)
        var findings = PairFindings(sync: [], replaced: [], unsettled: [])
        for picture in before.pictures where !picture.run.isAudioOnly {
            for sound in before.sounds(linkedTo: picture.run.links)
            where sound.run.isAudioOnly && paired(picture.run, sound.run, epsilon: epsilon) {
                unlinked(picture, sound, before: before, after: after, into: &findings)
                follow(picture, sound, before: before, in: after, lineage: lineage, known: diff.before.inStep, epsilon: epsilon,
                       into: &findings)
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
    static func descendants(of run: Located, in sameAsset: [Located]?, after: Side, lineage: EditLineage) -> [Located] {
        let own = lineage.descendants[run.key] ?? []
        let lineal = own.compactMap { after.byKey[$0] }.filter { $0.run.asset == run.run.asset && $0.run.isAudioOnly == run.run.isAudioOnly }
        let unclaimed = (sameAsset ?? []).filter { other in
            !lineage.claimed.contains(other.key) && other.run.isAudioOnly == run.run.isAudioOnly
                && other.run.sourceStart < run.run.sourceEnd && run.run.sourceStart < other.run.sourceEnd
        }
        return lineal + unclaimed
    }

    /// One pair followed piece by piece (Codex CXRCPT3 F): each run the picture lives on in against each run its sound lives
    /// on in, over the media both play, placed where that media was before the round, so neither a run that stayed nor a copy
    /// laid in its place vouches for another. The runs that stand for the clips (lineage) are compared as they are, each only
    /// with the other side's runs of its clips' link groups before the round, where those are known (Codex CXRCPT4 2: two
    /// linked pairs of one take now sharing some media are not each other's); a new run of the same media (a split's new half,
    /// a copy) only with what it is linked to, and where those disagree, which plays with which can't be told. A run of the
    /// pair left with no counterpart while the other side still plays is unverified.
    static func follow(_ pictureRun: Located, _ soundRun: Located, before: Side, in after: Side, lineage: EditLineage,
                       known: [PairInStep], epsilon: Double, into findings: inout PairFindings) {
        let picture = pictureRun.run, sound = soundRun.run
        guard let shared = overlap(picture, sound) else { return }
        // `held`: the offset the "before" holds; `was`: the one they are in step at, another only for a pair known in step at
        // this speed mapping. Known in step only at another mapping of the same media, the pair has no offset to go back to:
        // the "before" may hold a drift (a speed changed, slid and changed back, then undone: Codex CXRCPT11), so none is taken.
        let held = offset(picture, sound), ratio = sound.speed / picture.speed
        let mine = known.filter { $0.plays(picture, sound) }
        let was = mine.first { abs($0.ratio - ratio) <= 1e-9 }?.offset ?? held
        let uncertain = !mine.isEmpty && !mine.contains { abs($0.ratio - ratio) <= 1e-9 }
        func lineal(_ run: Located) -> [Located] {
            (lineage.descendants[run.key] ?? []).compactMap { after.byKey[$0] }
                .filter { $0.run.isActive && $0.run.asset == run.run.asset && $0.run.isAudioOnly == run.run.isAudioOnly }
        }
        let pictures = lineal(pictureRun), sounds = lineal(soundRun)
        let newPictures = unclaimed(of: pictureRun, in: after.picturesByAsset[picture.asset], lineage: lineage).filter(\.run.isActive)
        let newSounds = unclaimed(of: soundRun, in: after.soundsByAsset[sound.asset], lineage: lineage).filter(\.run.isActive)
        // Where the media a run plays was before the round, within the stretch the two shared.
        func placed(_ run: EditRun, as origin: EditRun) -> SourceSpan? {
            let from = max(run.sourceStart, origin.sourceStart), to = min(run.sourceEnd, origin.sourceEnd)
            let span = SourceSpan(start: max(origin.timelineTime(atSource: from), shared.start),
                                  end: min(origin.timelineTime(atSource: to), shared.end))
            return to > from && span.end - span.start > epsilon ? span : nil
        }
        func couple(_ shown: Located, _ heard: Located) -> Couple? {
            guard let a = placed(shown.run, as: picture), let b = placed(heard.run, as: sound),
                  min(a.end, b.end) - max(a.start, b.start) > epsilon else { return nil }
            return (shown, heard, overlap(shown.run, heard.run) ?? SourceSpan(start: shown.run.start, end: shown.run.end))
        }
        func linked(_ one: Located, _ other: Located) -> Bool { !Set(one.run.links).isDisjoint(with: other.run.links) }
        func groups(_ run: Located) -> Set<String> {
            Set(run.run.pieces.compactMap { before.pieceLinks["\(run.track.kind.rawValue):\($0)"] })
        }
        func partners(_ shown: Located, _ heard: Located) -> Bool {
            let one = groups(shown), other = groups(heard)
            return one.isEmpty || other.isEmpty || !one.isDisjoint(with: other)
        }
        let lineCouples = pictures.flatMap { shown in sounds.filter { partners(shown, $0) }.compactMap { couple(shown, $0) } }
        for one in lineCouples {
            drift(one, was: was, held: held, uncertain: uncertain, ratio: ratio, epsilon: epsilon, into: &findings)
        }
        let newCouples = newPictures.flatMap { shown in (sounds + newSounds).filter { linked(shown, $0) }.compactMap { couple(shown, $0) } }
            + newSounds.flatMap { heard in pictures.filter { linked($0, heard) }.compactMap { couple($0, heard) } }
        judge(newCouples, was: was, held: held, uncertain: uncertain, ratio: ratio, epsilon: epsilon, into: &findings)
        let coupled = Set((lineCouples + newCouples).flatMap { [$0.0.key, $0.1.key] })
        let allPictures = pictures + newPictures, allSounds = sounds + newSounds
        let shownAlone = allSounds.isEmpty ? [] : (pictures + newPictures.filter { shown in allSounds.contains { linked(shown, $0) } })
            .filter { !coupled.contains($0.key) && placed($0.run, as: picture) != nil }
        let heardAlone = allPictures.isEmpty ? [] : (sounds + newSounds.filter { heard in allPictures.contains { linked($0, heard) } })
            .filter { !coupled.contains($0.key) && placed($0.run, as: sound) != nil }
        for alone in shownAlone + heardAlone {
            let shown = alone.run.isAudioOnly ? picture.pieces[0] : alone.run.pieces[0]
            let heard = alone.run.isAudioOnly ? alone.run.pieces[0] : sound.pieces[0]
            findings.unsettled.insert(alone.key)
            findings.sync.append(SyncFinding(
                status: .unverified, picture: shown, sound: heard, at: SourceSpan(start: alone.run.start, end: alone.run.end),
                offsetBefore: held, offsetAfter: nil, speedChanged: false,
                why: "this part of the picture or its sound has no counterpart playing the same media any more: whether they play in step can't be told"
            ))
        }
    }

    typealias Couple = (Located, Located, SourceSpan)

    static func couples(_ pictures: [Located], _ sounds: [Located]) -> [Couple] {
        pictures.flatMap { picture in sounds.compactMap { sound in overlap(picture.run, sound.run).map { (picture, sound, $0) } } }
    }

    /// The new runs of this run's source that no run before lives on in.
    static func unclaimed(of run: Located, in sameAsset: [Located]?, lineage: EditLineage) -> [Located] {
        (sameAsset ?? []).filter { other in
            !lineage.claimed.contains(other.key) && other.run.isAudioOnly == run.run.isAudioOnly
                && other.run.sourceStart < run.run.sourceEnd && run.run.sourceStart < other.run.sourceEnd
        }
    }

    /// Couples that can't be told apart when their offsets disagree (unverified), else each compared with the pair before.
    static func judge(_ couples: [Couple], was: Double, held: Double, uncertain: Bool, ratio: Double, epsilon: Double,
                      into findings: inout PairFindings) {
        guard !couples.isEmpty else { return }
        let offsets = couples.map { offset($0.0.run, $0.1.run) }
        if let lowest = offsets.min(), let highest = offsets.max(), highest - lowest > epsilon {
            for couple in couples where ![was, held].contains(where: { abs(offset(couple.0.run, couple.1.run) - $0) <= epsilon }) {
                findings.unsettled.formUnion([couple.0.key, couple.1.key])
                findings.sync.append(SyncFinding(
                    status: .unverified, picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], at: couple.2,
                    offsetBefore: held, offsetAfter: nil, speedChanged: false,
                    why: "this picture and its sound are each used more than once now, at different offsets: which plays with which can't be told"
                ))
            }
            return
        }
        for couple in couples {
            drift(couple, was: was, held: held, uncertain: uncertain, ratio: ratio, epsilon: epsilon, into: &findings)
        }
    }

    /// One couple against the pair before: drift when the speed ratio changed, or the offset is neither what the "before"
    /// held (nothing new) nor the one the pair is in step at (put back). `uncertain`: no offset is known for its speed mapping,
    /// only for another: a change is unverified and nothing is offered to put it back.
    static func drift(_ couple: Couple, was: Double, held: Double, uncertain: Bool, ratio: Double, epsilon: Double,
                      into findings: inout PairFindings) {
        let now = offset(couple.0.run, couple.1.run)
        let speedChanged = abs(couple.1.run.speed / couple.0.run.speed - ratio) > 1e-9
        let known = PairInStep(picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], pictureAsset: couple.0.run.asset,
                               soundAsset: couple.1.run.asset, ratio: couple.1.run.speed / couple.0.run.speed, offset: was)
        guard speedChanged || (abs(now - was) > epsilon && abs(now - held) > epsilon) else {
            if !speedChanged, abs(was - held) > epsilon, abs(now - held) <= epsilon { findings.inStep.append(known) }
            return
        }
        findings.unsettled.formUnion([couple.0.key, couple.1.key])
        if uncertain, !speedChanged {
            findings.sync.append(SyncFinding(
                status: .unverified, picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], at: couple.2,
                offsetBefore: held, offsetAfter: now, speedChanged: false,
                why: "this picture and its sound were last known in step at another speed: whether they play in step now can't be told"
            ))
            return
        }
        if !speedChanged { findings.inStep.append(known) }
        findings.sync.append(SyncFinding(
            status: .drift, picture: couple.0.run.pieces[0], sound: couple.1.run.pieces[0], at: couple.2,
            offsetBefore: held, offsetAfter: now, speedChanged: speedChanged,
            why: speedChanged ? "the picture and its sound now play at different speeds"
                : "the sound now plays \(Int((abs(now - held) * 1000).rounded())) ms \(now > held ? "later" : "earlier") against its picture than before",
            inStepOffset: abs(was - held) > epsilon ? was : nil
        ))
    }

    /// Clip by clip, each picture clip and each sound clip it was linked to before, both still there by id: no longer in one
    /// link group means moving one no longer moves the other, though both may still play in step (partners swapped between
    /// two repeats or between two joined pieces, or unlinked).
    static func unlinked(_ picture: Located, _ sound: Located, before: Side, after: Side, into findings: inout PairFindings) {
        for pictureClip in picture.run.pieces {
            guard let group = before.pieceLinks["picture:\(pictureClip)"] else { continue }
            for soundClip in sound.run.pieces where before.pieceLinks["sound:\(soundClip)"] == group {
                guard let pictureNow = after.runOfPiece["picture:\(pictureClip)"], let soundNow = after.runOfPiece["sound:\(soundClip)"]
                else { continue }
                let pictureLink = after.pieceLinks["picture:\(pictureClip)"]
                guard pictureLink == nil || pictureLink != after.pieceLinks["sound:\(soundClip)"] else { continue }
                findings.unsettled.formUnion([pictureNow.key, soundNow.key])
                findings.sync.append(SyncFinding(
                    status: .unlinked, picture: pictureClip, sound: soundClip,
                    at: overlap(pictureNow.run, soundNow.run) ?? SourceSpan(start: pictureNow.run.start, end: pictureNow.run.end),
                    offsetBefore: offset(picture.run, sound.run), offsetAfter: offset(pictureNow.run, soundNow.run), speedChanged: false,
                    why: "this picture and its own sound are no longer linked to each other: moving one no longer moves the other"
                ))
            }
        }
    }

    /// Pictures whose own sound was heard before and is not now, where another file's sound in their link group plays.
    static func replacedSounds(_ diff: EditDiff, before: Side, after: Side, lineage: EditLineage) -> [ReplacedSound] {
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
