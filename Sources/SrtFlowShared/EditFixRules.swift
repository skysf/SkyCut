import Foundation

// MARK: - Whether a fix's dry run may be applied (plan section 8, "Dry run")
//
// What it covers: the test every fix passes on its dry run, the whole settled transaction run on a copy (magnet, linkage, shapes,
// track colors) and diffed with the shared snapshot code against the state it starts from. It is refused when it would change
// anything beyond its own span: the whole film (only a cut's ripple may change the length), a text, shape, filter or subtitle,
// a clip's track, more black on V1's picture (a gap opened), or any media other than what the fix itself may change (what an edit touched is
// measured as for a person's edit, EditHandsOff, a cut moved by a clip's in point counting only the seconds its head slipped);
// when anything it touches meets a hands-off range; when a heard word would be lost or added, or, on any sound whose window it
// moves (linked partners included), a known word's midpoint is crossed or a known word is cut at the new edge, whatever its
// role, or its words aren't known there (a sound that may carry words);
// against the state just before it, for every kind, when a sound would move against a picture it is linked to (out of step
// before or not), a seam other than the edge it moves would open or overlap (any track), or a clip it moves has a fade, a
// transition, an animation or a J/L offset at an edge; and, for a picture's sound put back in step, when the pair is still not
// as it was before the round.
// What it doesn't: running the dry run (the App's EditFixDryRun), proposing fixes (EditFixes).

extension EditFixes {
    /// Why the dry run `dryRun` of `proposal` can't be applied (its English text is the held fix's `why`), or nil. `allowed`: the media the fix itself changes (per clip, from
    /// the edit before it settled); `clips`: the clips it edits (the fixed clip and the partners that follow it); `handsOff`: what
    /// the person changed by hand; `roundBefore`: the state before the round (a resync is checked against it).
    public static func refusal(_ proposal: FixProposal, dryRun: EditDiff, allowed: [HandsOffRange], clips: Set<String>,
                               words: WordRevision, handsOff: [HandsOffRange], roundBefore: EditSnapshot?) -> HeldFix.Reason? {
        let epsilon = dryRun.tolerances.epsilon
        let output = dryRun.output.filter { !($0.what == "length" && proposal.fix.kind == .cutIntoPause) }
        if let change = output.first { return .wholeFilm("\(change.lane.map { "\($0) " } ?? "")\(change.what)") }
        if !dryRun.items.isEmpty { return .otherItems }
        if !dryRun.crossMoves.isEmpty { return .otherTrack }
        if black(in: dryRun.after) > black(in: dryRun.before) + epsilon { return .blackGap }
        let touched = EditHandsOff.ranges(dryRun, slipping: clips)
        if let beyond = touched.first(where: { range in !allowed.contains { within(range, $0, epsilon: epsilon) } }) {
            let name = URL(fileURLWithPath: beyond.file).lastPathComponent
            return .beyondSpan("\(name) \(EditReceiptSummary.seconds(beyond.source.start))–\(EditReceiptSummary.seconds(beyond.source.end)) s")
        }
        if touched.contains(where: { EditHandsOff.meets(handsOff, asset: $0.asset, file: $0.file, span: $0.source, epsilon: epsilon) != nil }) {
            return .handsOff
        }
        let heard = EditWords.changes(dryRun, words: words)
        if !heard.lost.isEmpty || !heard.added.isEmpty { return .wouldChangeWords(nil) }
        if let reason = movedEdgeWords(dryRun, words: words) { return reason }
        if let reason = around(proposal, dryRun) { return reason }
        if proposal.fix.kind == .resync {
            guard let roundBefore else { return .noStateBefore }
            let pairs = EditPairs.check(EditDiff.make(before: roundBefore, after: dryRun.after, tolerances: dryRun.tolerances))
            if pairs.sync.contains(where: { $0.sound == proposal.fix.clip }) { return .stillOutOfStep }
        }
        return nil
    }

    /// Every heard sound whose source window the settled fix moves (the fixed clip and every partner that followed it) held to
    /// the proposal's own word test (Codex CXRCPT5 finding 1): no known word's midpoint between the old edge and the new, no
    /// known word cut at the new edge, whatever the sound's role; and, for a sound that may carry words, its words known where an
    /// edge moved (none known: held). Music, effects, ambience and objects need no words there, but the words known for them
    /// count (CXRCPT6 finding 5: an ambience or music role used to skip them).
    static func movedEdgeWords(_ dryRun: EditDiff, words: WordRevision) -> HeldFix.Reason? {
        let epsilon = dryRun.tolerances.epsilon
        for track in dryRun.tracks where track.kind == .sound {
            for change in track.changed {
                let before = track.before[change.before], after = track.after[change.after]
                guard after.isActive, before.asset == after.asset else { continue }
                for (old, new) in [(before.sourceStart, after.sourceStart), (before.sourceEnd, after.sourceEnd)] where abs(old - new) > epsilon {
                    let moved = SourceSpan(start: min(old, new), end: max(old, new))
                    let index = words.assets[after.asset]
                    if after.mayCarryWords, !(index.map { covers($0.covered, moved) } ?? false) { return .wordsNotKnown }
                    if let word = index?.words.first(where: { moved.contains($0.midpoint) || ($0.start < new - epsilon && new + epsilon < $0.end) }) {
                        return .wouldChangeWords(word.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
        return nil
    }

    /// What a fix may not do around what it changes, against the state just before it (Codex CXRCPT5 finding 2; Other findings,
    /// deliberate sound shaping): move a sound against a picture it is linked to (`displaced`; a resync's own sound is checked
    /// against the state before the round instead); open a gap or make an overlap, on any track, at a seam other than the edge it
    /// moves (its clips' tail for an out point, their head for an in point); move a clip with a fade, a transition or an
    /// animation at either edge; or move a cut on a clip whose linked clip's edge sits apart from its own (a J or L cut).
    static func around(_ proposal: FixProposal, _ dryRun: EditDiff) -> HeldFix.Reason? {
        let epsilon = dryRun.tolerances.epsilon, fix = proposal.fix
        if displaced(dryRun, except: fix.kind == .resync ? fix.clip : nil) { return .beyondSpan("a picture and its sound out of step") }
        let moved = movedClips(dryRun, resync: fix.kind == .resync ? fix.clip : nil)
        for track in dryRun.after.tracks {
            let was = Dictionary((dryRun.before.track(track.id)?.pieces ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let pieces = track.pieces.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            for (a, b) in zip(pieces, pieces.dropFirst()) {
                guard let a0 = was[a.id], let b0 = was[b.id] else { continue }
                let own = (fix.field == .sourceOut && moved.contains(a.id)) || (fix.field == .sourceIn && moved.contains(b.id))
                let gap = b.start - a.end, gapBefore = b0.start - a0.end
                guard !own, gap > gapBefore + epsilon || (gap < -epsilon && gap < gapBefore - epsilon) else { continue }
                return .beyondSpan("\(track.name) \(gap > gapBefore ? "gap" : "overlap") at \(EditReceiptSummary.seconds(a.end)) s")
            }
        }
        let pieces = dryRun.before.tracks.flatMap(\.pieces), shaped = pieces.filter { moved.contains($0.id) }
        if shaped.contains(where: { !$0.head.isNeutral || !$0.tail.isNeutral }) { return .softEdge }
        guard fix.kind != .resync else { return nil }   // its edges are checked against the state before the round (EditFixes)
        let apart = shaped.contains { piece in
            piece.link.map { link in
                pieces.contains { $0.link == link && (abs($0.start - piece.start) > epsilon || abs($0.end - piece.end) > epsilon) }
            } ?? false
        }
        return apart ? .deliberateOffset : nil
    }

    /// Whether the fix moves a sound against a picture it is linked to (Codex CXRCPT6 finding 6): a picture and an audio-only
    /// sound of one link group, playing together before or after it, each still there, keep the mapping between them (how late
    /// the sound's media plays against the picture's, their speeds), out of step before the fix or not. `resync`: the sound a
    /// resync moves on purpose. Linear in the pieces: sounds are looked up by link group.
    static func displaced(_ dryRun: EditDiff, except resync: String?) -> Bool {
        func pieces(_ snapshot: EditSnapshot, _ kind: SnapshotTrack.Kind) -> [SnapshotPiece] {
            snapshot.tracks.filter { $0.kind == kind }.flatMap(\.pieces)
        }
        func byID(_ pieces: [SnapshotPiece]) -> [String: SnapshotPiece] {
            Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        func anchor(_ piece: SnapshotPiece) -> Double { piece.start - piece.sourceStart / max(piece.speed, 1e-9) }
        func together(_ a: SnapshotPiece, _ b: SnapshotPiece) -> Bool { min(a.end, b.end) > max(a.start, b.start) }
        let picturesNow = byID(pieces(dryRun.after, .picture)), soundsNow = byID(pieces(dryRun.after, .sound))
        let linked = Dictionary(grouping: pieces(dryRun.before, .sound).filter { $0.isAudioOnly && $0.link != nil && $0.id != resync },
                                by: { $0.link ?? "" })
        for picture in pieces(dryRun.before, .picture) where !picture.isAudioOnly {
            guard let link = picture.link, let sounds = linked[link], let pictureNow = picturesNow[picture.id] else { continue }
            for sound in sounds {
                guard let soundNow = soundsNow[sound.id], together(picture, sound) || together(pictureNow, soundNow) else { continue }
                let was = anchor(sound) - anchor(picture), now = anchor(soundNow) - anchor(pictureNow)
                let ratio = sound.speed / picture.speed, ratioNow = soundNow.speed / pictureNow.speed
                if abs(now - was) > dryRun.tolerances.epsilon || abs(ratioNow - ratio) > 1e-9 { return true }
            }
        }
        return false
    }

    /// The clips whose media window the fix changes (the fixed clip and the partners that followed it: clips a ripple only moved
    /// keep theirs), and a resync's sound, which it moves whole.
    static func movedClips(_ dryRun: EditDiff, resync: String?) -> Set<String> {
        let epsilon = dryRun.tolerances.epsilon
        var moved: Set<String> = resync.map { [$0] } ?? []
        for track in dryRun.after.tracks {
            let was = Dictionary((dryRun.before.track(track.id)?.pieces ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for piece in track.pieces {
                guard let old = was[piece.id] else { continue }
                if abs(old.sourceStart - piece.sourceStart) > epsilon || abs(old.sourceEnd - piece.sourceEnd) > epsilon { moved.insert(piece.id) }
            }
        }
        return moved
    }

    /// The seconds of V1's picture with nothing shown, from the film's start: gaps between shown pieces by V1's own seam rule.
    static func black(in snapshot: EditSnapshot) -> Double {
        guard let track = snapshot.track("picture:main") else { return 0 }
        var black = 0.0, end = 0.0
        for piece in track.pieces.filter({ $0.level > 0 }).sorted(by: { $0.start < $1.start }) {
            if piece.start > end, !track.seam.isSeam(gap: piece.start - end) || end == 0 { black += piece.start - end }
            end = max(end, piece.end)
        }
        return black
    }

    /// `range` lies inside `allowed`: the same media, its seconds within (ends included).
    static func within(_ range: HandsOffRange, _ allowed: HandsOffRange, epsilon: Double) -> Bool {
        (range.asset == allowed.asset || (!range.file.isEmpty && range.file == allowed.file))
            && range.source.start >= allowed.source.start - epsilon && range.source.end <= allowed.source.end + epsilon
    }
}
