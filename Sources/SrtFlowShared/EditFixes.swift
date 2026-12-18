import Foundation

// MARK: - The receipt's fixes: only ones that leave every heard word as it is (plan section 8, the user's decision 3)
//
// What it covers: the fixes a receipt offers for its frozen "after", each a change to one clip as edit_clip names it:
// 1. cut_into_pause: a cut on speech moved to the cut judge's own suggestion, only when that lies inside a measured pause
//    within the judge's reach (0.3 s), on a hard edge, with the media's words known there, and no word changes state: no word's
//    midpoint lies between the cut and its new place (a word heard stays heard and is made whole, a fragment not heard goes),
//    and no word is cut at the new place;
// 2. click_fade: the side of a hard edge that is louder than the click line next to it gets the short fade (10 ms, which the
//    App's audio-fade clamp may shorten), never a crossfade (that would widen source windows); not on a side whose cut is moved;
// 3. resync: a picture's own sound the round put out of step (drift, the same speed) slid back to the offset it had before the
//    round, only when neither clip was trimmed this round and the pair's edges then sit as before (none with a deliberate edge
//    offset: a J or L cut).
// Each carries the media it may change (its own span); one that touches a hands-off range is held already here. Held fixes are
// listed with why. What applying one really does is checked by the App's dry run against `refusal` (EditFixRules).
// What it doesn't: measuring (the cut judge, in the App), the dry run and applying (the App's EditFixDryRun, EditFixApply).

/// One fix the receipt offers: a change to one clip, as edit_clip names it.
public struct ReceiptFix: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case cutIntoPause = "cut_into_pause"
        case clickFade = "click_fade"
        case resync
    }

    public enum Field: String, Codable, Sendable {
        case sourceIn = "source_in"
        case sourceOut = "source_out"
        case fadeIn = "fade_in"
        case fadeOut = "fade_out"
        case start
    }

    /// "f1", "f2"… in the receipt's order.
    public var id: String
    public var kind: Kind
    /// The track's name (V1, A1) and where it is, in timeline seconds after the round.
    public var track: String
    public var at: Double
    public var clip: String
    public var field: Field
    /// The field's value now and after the fix (the clip's own seconds; a fade's length; a start on the timeline).
    public var from: Double
    public var to: Double
    /// cut_into_pause: the word the cut is in.
    public var word: String?
    public var why: String

    public init(id: String, kind: Kind, track: String, at: Double, clip: String, field: Field, from: Double, to: Double,
                word: String?, why: String) {
        self.id = id
        self.kind = kind
        self.track = track
        self.at = at
        self.clip = clip
        self.field = field
        self.from = from
        self.to = to
        self.word = word
        self.why = why
    }
}

/// A fix found but not ready: why it is held (the AI or the person can still do it by hand when the user asks).
public struct HeldFix: Codable, Equatable, Sendable {
    public var id: String
    public var kind: ReceiptFix.Kind
    public var track: String
    public var at: Double
    public var clip: String
    /// The reason's English text, for the AI.
    public var why: String
    /// Why, as a kind (EditReceiptKinds) the App says in the person's language; not in the JSON.
    public var reason: Reason = .cantApply("")

    public init(id: String, kind: ReceiptFix.Kind, track: String, at: Double, clip: String, reason: Reason) {
        self.id = id
        self.kind = kind
        self.track = track
        self.at = at
        self.clip = clip
        self.why = reason.text
        self.reason = reason
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, track, at, clip, why
    }
}

/// The receipt's fixes: the ready ones (applied together with edit_clips apply_fixes=<revision>), and the held ones.
public struct ReceiptFixes: Codable, Equatable, Sendable {
    /// The receipt's frozen "after" these are for: the project must still be exactly that when they are applied.
    public var revision: String
    public var ready: [ReceiptFix]
    public var held: [HeldFix]

    public init(revision: String, ready: [ReceiptFix], held: [HeldFix]) {
        self.revision = revision
        self.ready = ready
        self.held = held
    }
}

/// A proposed fix and the media it may change (its own span), for the dry run.
public struct FixProposal: Equatable, Sendable {
    public var fix: ReceiptFix
    public var asset: String
    public var file: String
    public var media: SourceSpan

    public init(fix: ReceiptFix, asset: String, file: String, media: SourceSpan) {
        self.fix = fix
        self.asset = asset
        self.file = file
        self.media = media
    }
}

public enum EditFixes {
    /// The fixes for the receipt's diff, judged cuts and pairs, in timeline order, numbered f1, f2… across both lists.
    public static func propose(diff: EditDiff, cuts: [EditCut], words: WordRevision, sync: [SyncFinding],
                               handsOff: [HandsOffRange]) -> (proposed: [FixProposal], held: [HeldFix]) {
        let tolerances = diff.tolerances
        var found: [Result<FixProposal, Held>] = []
        for cut in cuts {
            var moved: Set<Bool> = []
            for (side, atEnd) in [(cut.outgoing, true), (cut.incoming, false)] {
                guard let side, let result = cutIntoPause(cut, side: side, atEnd: atEnd, words: words, tolerances: tolerances,
                                                          handsOff: handsOff) else { continue }
                if case .success = result { moved.insert(atEnd) }
                found.append(result)
            }
            guard let hint = EditCuts.clickHint(cut, tolerances: tolerances) else { continue }
            for (side, atEnd) in [(cut.outgoing, true), (cut.incoming, false)] where !moved.contains(atEnd) {
                guard let side, let level = side.levelDB, level > hint.lineDB else { continue }
                found.append(clickFade(cut, side: side, atEnd: atEnd, run: run(of: side.clip, track: cut.track, in: diff),
                                       tolerances: tolerances, handsOff: handsOff))
            }
        }
        for finding in sync where finding.status == .drift {
            found.append(resync(finding, diff: diff, handsOff: handsOff))
        }
        var proposed: [FixProposal] = [], held: [HeldFix] = []
        let ordered = found.sorted { at($0) < at($1) }
        for (index, result) in ordered.enumerated() {
            switch result {
            case .success(var proposal):
                proposal.fix.id = "f\(index + 1)"
                proposed.append(proposal)
            case .failure(let reason):
                held.append(HeldFix(id: "f\(index + 1)", kind: reason.kind, track: reason.track, at: reason.at, clip: reason.clip,
                                    reason: reason.reason))
            }
        }
        return (proposed, held)
    }

    /// A fix that is not proposed, and why.
    struct Held: Error {
        let kind: ReceiptFix.Kind
        let track: String
        let at: Double
        let clip: String
        let reason: HeldFix.Reason
    }

    private static func at(_ result: Result<FixProposal, Held>) -> Double {
        switch result {
        case .success(let proposal): return proposal.fix.at
        case .failure(let held): return held.at
        }
    }

    // MARK: Cuts on speech

    /// nil when the side is not on speech.
    static func cutIntoPause(_ cut: EditCut, side: CutSide, atEnd: Bool, words: WordRevision, tolerances: EditTolerances,
                             handsOff: [HandsOffRange]) -> Result<FixProposal, Held>? {
        guard let verdict = side.verdict, verdict.kind == .onSpeech else { return nil }
        func hold(_ reason: HeldFix.Reason) -> Result<FixProposal, Held> {
            .failure(Held(kind: .cutIntoPause, track: cut.trackName, at: side.at, clip: side.clip, reason: reason))
        }
        guard side.edge.isNeutral else { return hold(.softEdge) }
        guard let to = atEnd ? verdict.suggestedSourceOut : verdict.suggestedSourceIn, let target = verdict.suggestedMediaTime else {
            return hold(.noBetterPlace)
        }
        guard verdict.suggestedInPause == true else { return hold(.noPause) }
        let now = side.sourceTime
        guard abs(target - now) <= tolerances.fixReach + tolerances.epsilon else {
            return hold(.pauseTooFar(tolerances.fixReach))
        }
        guard let index = words.assets[side.asset] else { return hold(.noWordData) }
        let moved = SourceSpan(start: min(now, target), end: max(now, target))
        guard covers(index.covered, moved) else { return hold(.wordsNotKnown) }
        let between = index.words.filter { $0.midpoint >= moved.start && $0.midpoint < moved.end }
        guard between.isEmpty else {
            return hold(.wouldChangeWords(EditWords.joined(between.map(\.text))))
        }
        if let cut = index.words.first(where: { $0.start < target - tolerances.epsilon && target + tolerances.epsilon < $0.end }) {
            return hold(.wouldStillCut(cut.text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if EditHandsOff.meets(handsOff, asset: side.asset, file: side.file, span: moved, epsilon: tolerances.epsilon) != nil {
            return hold(.handsOff)
        }
        let word = (index.words.first { $0.start < now && now < $0.end }?.text ?? verdict.word ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fix = ReceiptFix(id: "", kind: .cutIntoPause, track: cut.trackName, at: side.at, clip: side.clip,
                             field: atEnd ? .sourceOut : .sourceIn, from: to - (target - now), to: to,
                             word: word.isEmpty ? nil : word,
                             why: "moves the cut into the pause next to it, so every word heard stays and none is cut")
        return .success(FixProposal(fix: fix, asset: side.asset, file: side.file, media: moved))
    }

    /// Whether `spans` (sorted by start) cover all of `span`.
    static func covers(_ spans: [SourceSpan], _ span: SourceSpan) -> Bool {
        var cursor = span.start
        for covered in spans where covered.start <= cursor + 1e-6 && covered.end > cursor {
            cursor = covered.end
            if cursor >= span.end - 1e-6 { return true }
        }
        return cursor >= span.end - 1e-6
    }

    // MARK: Clicks

    static func clickFade(_ cut: EditCut, side: CutSide, atEnd: Bool, run: EditRun?, tolerances: EditTolerances,
                          handsOff: [HandsOffRange]) -> Result<FixProposal, Held> {
        func hold(_ reason: HeldFix.Reason) -> Result<FixProposal, Held> {
            .failure(Held(kind: .clickFade, track: cut.trackName, at: side.at, clip: side.clip, reason: reason))
        }
        let speed = run?.speed ?? 1
        let reach = tolerances.clickFade * speed
        let media = atEnd ? SourceSpan(start: max(0, side.sourceTime - reach), end: side.sourceTime)
            : SourceSpan(start: side.sourceTime, end: side.sourceTime + reach)
        if EditHandsOff.meets(handsOff, asset: side.asset, file: side.file, span: media, epsilon: tolerances.epsilon) != nil {
            return hold(.handsOff)
        }
        let fix = ReceiptFix(id: "", kind: .clickFade, track: cut.trackName, at: side.at, clip: side.clip,
                             field: atEnd ? .fadeOut : .fadeIn, from: 0, to: tolerances.clickFade, word: nil,
                             why: "a short fade where the sound is loud right at a hard cut (a click hint)")
        return .success(FixProposal(fix: fix, asset: side.asset, file: side.file, media: media))
    }

    /// The run after the round on `track` that holds `clip`.
    static func run(of clip: String, track: String, in diff: EditDiff) -> EditRun? {
        diff.track(track)?.after.first { $0.pieces.contains(clip) }
    }

    // MARK: Picture and sound out of step

    static func resync(_ finding: SyncFinding, diff: EditDiff, handsOff: [HandsOffRange]) -> Result<FixProposal, Held> {
        let epsilon = diff.tolerances.epsilon
        let soundTrack = diff.after.tracks.first { $0.kind == .sound && $0.pieces.contains { $0.id == finding.sound } }
        func hold(_ reason: HeldFix.Reason) -> Result<FixProposal, Held> {
            .failure(Held(kind: .resync, track: soundTrack?.name ?? "", at: finding.at.start, clip: finding.sound, reason: reason))
        }
        guard !finding.speedChanged, let offsetAfter = finding.offsetAfter else {
            return hold(.speedChanged)
        }
        let target = finding.inStepOffset ?? finding.offsetBefore   // the offset the pair is in step at
        let delta = target - offsetAfter
        guard let soundAfter = piece(finding.sound, .sound, in: diff.after), let soundBefore = piece(finding.sound, .sound, in: diff.before),
              let pictureAfter = piece(finding.picture, .picture, in: diff.after),
              let pictureBefore = piece(finding.picture, .picture, in: diff.before) else {
            return hold(.pairUnknown)
        }
        func sameWindow(_ a: SnapshotPiece, _ b: SnapshotPiece) -> Bool {
            abs(a.sourceStart - b.sourceStart) <= epsilon && abs(a.sourceEnd - b.sourceEnd) <= epsilon && a.speed == b.speed
        }
        guard sameWindow(soundAfter, soundBefore), sameWindow(pictureAfter, pictureBefore) else {
            return hold(.trimmed)
        }
        // The edges as they were in step: a "before" holding the pair drifted (PairInStep) holds its sound `lag` late.
        func anchor(_ piece: SnapshotPiece) -> Double { piece.start - piece.sourceStart / max(piece.speed, 1e-9) }
        let lag = anchor(soundBefore) - anchor(pictureBefore) - target
        let headBefore = soundBefore.start - lag - pictureBefore.start, tailBefore = soundBefore.end - lag - pictureBefore.end
        guard abs(soundAfter.start + delta - pictureAfter.start - headBefore) <= epsilon,
              abs(soundAfter.end + delta - pictureAfter.end - tailBefore) <= epsilon else {
            return hold(.deliberateOffset)
        }
        let media = SourceSpan(start: soundAfter.sourceStart, end: soundAfter.sourceEnd)
        if EditHandsOff.meets(handsOff, asset: soundAfter.asset, file: soundAfter.file, span: media, epsilon: epsilon) != nil {
            return hold(.handsOff)
        }
        let fix = ReceiptFix(id: "", kind: .resync, track: soundTrack?.name ?? "", at: finding.at.start, clip: finding.sound,
                             field: .start, from: soundAfter.start, to: soundAfter.start + delta, word: nil,
                             why: String(format: "slides the sound back in step with its picture, as before the round (%+.3f s)", delta))
        return .success(FixProposal(fix: fix, asset: soundAfter.asset, file: soundAfter.file, media: media))
    }

    static func piece(_ id: String, _ kind: SnapshotTrack.Kind, in snapshot: EditSnapshot) -> SnapshotPiece? {
        for track in snapshot.tracks where track.kind == kind {
            if let piece = track.pieces.first(where: { $0.id == id }) { return piece }
        }
        return nil
    }
}
