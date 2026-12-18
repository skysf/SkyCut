import Foundation

// MARK: - The receipt's spots, what it could not check, its summary line, and its rounding for JSON
//
// What it covers (docs/plans/2026-12-17-edit-receipt.md sections 3, 4.7): the spots to watch, as short time ranges after the
// round (every edited span with material in it, every moved edge and every finding, padded by `spotPadding` each side,
// clamped to the film, merged, in order; a hole is watched where its material was, never as the whole hole); the
// list of what could not be checked and why (media identity not proven, heard spans without words, cut sides not measured,
// pairs that can't be told); the one-line summary, which names the unverified parts (the default is never "clean"); the
// copy the JSON is written from, seconds to the millisecond and levels to a tenth of a dB.
// What it doesn't: the findings (EditReceipt and the steps it calls).

enum EditReceiptSummary {
    static func spots(_ receipt: EditReceipt, diff: EditDiff) -> [Spot] {
        var marks: [(SourceSpan, SpotReason)] = []
        let parts = Dictionary((receipt.moments?.partRenders ?? []).map { ($0.shot, $0) }, uniquingKeysWith: { first, _ in first })
        for track in diff.tracks {
            // A span where only a gap changed is marked by the edges that moved (below), never as the whole gap.
            for span in track.spans where !(span.beforeRuns.isEmpty && span.afterRuns.isEmpty) {
                let edited = SpotReason.edited(track: track.name, sound: track.kind == .sound)
                // Only part renders that kept the clip's movie: the frames they drew, not the whole shot (code-shots plan 9).
                if let redrawn = narrowed(span, track, parts) {
                    for drawn in redrawn { marks.append((drawn, edited)) }
                } else {
                    marks.append((span.after, edited))
                }
            }
        }
        marks += EditMomentSpots.marks(receipt.moments)
        for move in receipt.moves {
            let why = SpotReason.moved(track: move.track, sound: move.kind == .sound, shift: move.shift)
            for edge in move.edges { marks.append((SourceSpan(start: edge, end: edge), why)) }
        }
        for cut in receipt.cuts where !cut.clean || cut.clickHint != nil {
            let kinds = Set([cut.outgoing, cut.incoming].compactMap { $0 }.map { $0.verdict?.kind ?? .unverified }).sorted { $0.rawValue < $1.rawValue }
            let why = cut.clickHint != nil ? SpotReason.clickHint(track: cut.track) : .cut(track: cut.track, verdicts: kinds)
            marks.append((SourceSpan(start: cut.at, end: cut.at), why))
        }
        for word in receipt.words.clipped {
            marks.append((SourceSpan(start: word.at, end: word.at), .clippedWord(word.word, maybe: word.state != .clipped)))
        }
        for finding in receipt.sync { marks.append((finding.at, .sync(finding.status))) }
        for replaced in receipt.replacedSound { marks.append((replaced.at, .replacedSound(replaced.status))) }
        for cue in receipt.subtitles { marks.append((cue.at, .subtitle)) }
        for clip in receipt.frameRate { marks.append((clip.at, .frameRate(clip.frameRate, project: clip.projectFrameRate))) }
        for item in receipt.items { if let after = item.after { marks.append((after, .item(item.item, item.kind))) } }
        let length = max(diff.after.output.length, 0), padding = diff.tolerances.spotPadding
        var spots: [Spot] = []
        for (span, reason) in marks.sorted(by: { $0.0.start < $1.0.start }) {
            let from = min(max(0, span.start - padding), length), to = max(min(length, span.end + padding), from)
            // The change's own time, for the person's rows: unpadded, clamped to the film.
            let mark = SpotMark(reason: reason, at: min(max(0, span.start), length))
            if var last = spots.last, from <= last.to {
                last.to = max(last.to, to)
                // The JSON's reasons stay as they were: one text once (two kinds can read the same at a millisecond). The kinds
                // are kept apart: a replaced sound that needs a look beside one not verified reads the same and is not the same
                // group (Codex CXRCPT5).
                if !last.reasons.contains(reason.text) { last.reasons.append(reason.text) }
                if !last.marks.contains(where: { $0.reason == reason }) { last.marks.append(mark) }
                spots[spots.count - 1] = last
            } else {
                spots.append(Spot(from: from, to: to, reasons: [reason.text], marks: [mark]))
            }
        }
        return spots
    }

    /// The frames an edited span's part renders drew, when it holds nothing else (the same shots before and after, each narrowed).
    static func narrowed(_ span: EditedSpan, _ track: EditTrackDiff, _ parts: [String: PartRender]) -> [SourceSpan]? {
        guard !parts.isEmpty, !span.afterRuns.isEmpty else { return nil }
        let after = span.afterRuns.flatMap { track.after[$0].pieces }, before = span.beforeRuns.flatMap { track.before[$0].pieces }
        guard Set(after) == Set(before), after.allSatisfy({ parts[$0] != nil }) else { return nil }
        return after.flatMap { parts[$0]!.redrawn }
    }

    static func couldNotCheck(_ receipt: EditReceipt, diff: EditDiff, uncheckedCues: [SnapshotCue] = []) -> [String] {
        var result: [String] = []
        if !uncheckedCues.isEmpty {
            let named = uncheckedCues.prefix(5).map { cue -> String in
                let text = cue.text.count > 40 ? String(cue.text.prefix(40)) + "…" : cue.text
                return "\(seconds(cue.start))–\(seconds(cue.end)) s “\(text)” (\(cue.id))"
            }
            result.append("subtitles: \(uncheckedCues.count) line(s) not checked against the words heard, speech under them has no "
                + "word data: \(named.joined(separator: "; "))\(uncheckedCues.count > 5 ? "; …" : "")")
        }
        let unproven = Set(diff.tracks.flatMap { $0.before + $0.after }.filter { !$0.assetProven }.map(\.file)).sorted()
        if !unproven.isEmpty {
            result.append("media identity not proven (compared by path): \(unproven.joined(separator: ", "))")
        }
        if !receipt.words.unknown.isEmpty {
            let files = Set(receipt.words.unknown.map(\.file)).count
            result.append("words: \(receipt.words.unknown.count) heard stretch(es) in \(files) file(s) have no word data (see words.unknown)")
        }
        let unmeasured = receipt.cuts.flatMap { [$0.outgoing, $0.incoming].compactMap { $0 } }.filter { ($0.verdict?.kind ?? .unverified) == .unverified }
        if !unmeasured.isEmpty { result.append("cuts: \(unmeasured.count) cut side(s) not measured") }
        let unclear = receipt.sync.filter { $0.status == .unverified }.count + receipt.replacedSound.filter { $0.status == .unverified }.count
        if unclear > 0 { result.append("pairs: \(unclear) picture-sound pair(s) can't be told apart") }
        return result
    }

    static func summary(_ receipt: EditReceipt) -> String {
        var parts: [String] = []
        let lost = receipt.words.lost.reduce(0) { $0 + $1.words }, added = receipt.words.added.reduce(0) { $0 + $1.words }
        if lost > 0 { parts.append("\(lost) word(s) lost in \(receipt.words.lost.count) passage(s)") }
        if added > 0 { parts.append("\(added) word(s) added") }
        let clipped = receipt.words.clipped.filter { $0.state == .clipped }.count
        let maybe = receipt.words.clipped.count - clipped
        if clipped > 0 { parts.append("\(clipped) word(s) clipped") }
        if maybe > 0 { parts.append("\(maybe) word(s) maybe clipped") }
        let onSpeech = receipt.cuts.filter { $0.outgoing?.verdict?.kind == .onSpeech || $0.incoming?.verdict?.kind == .onSpeech }.count
        if onSpeech > 0 { parts.append("\(onSpeech) cut(s) on speech") }
        let clicks = receipt.cuts.filter { $0.clickHint != nil }.count
        if clicks > 0 { parts.append("\(clicks) click hint(s)") }
        let drift = receipt.sync.filter { $0.status == .drift }.count
        if drift > 0 { parts.append("\(drift) picture(s) out of step with their sound") }
        let unlinked = receipt.sync.filter { $0.status == .unlinked }.count
        if unlinked > 0 { parts.append("\(unlinked) picture(s) no longer linked to their own sound") }
        if !receipt.replacedSound.isEmpty { parts.append("\(receipt.replacedSound.count) replaced sound(s) to look at") }
        if !receipt.subtitles.isEmpty { parts.append("\(receipt.subtitles.count) subtitle(s) not matching") }
        if !receipt.frameRate.isEmpty { parts.append("\(receipt.frameRate.count) clip(s) at another frame rate") }
        if !receipt.output.isEmpty {
            parts.append("output: " + receipt.output.map { ($0.lane.map { "\($0) " } ?? "") + $0.what }.joined(separator: ", "))
        }
        if !receipt.moves.isEmpty {
            let runs = receipt.moves.reduce(0) { $0 + $1.runs }
            let listed = receipt.moves.prefix(3).map { "\($0.track) \($0.kind == .sound ? "sound" : "picture") \(signed($0.shift)) s" }
            parts.append("\(runs) run(s) moved against what is around them (\(listed.joined(separator: ", "))\(receipt.moves.count > 3 ? ", …" : ""))")
        }
        parts += EditMomentSpots.summary(receipt.moments)
        if !receipt.gaps.isEmpty {
            let listed = receipt.gaps.prefix(3).map { "\($0.track) \(seconds($0.before)) → \(seconds($0.after)) s" }
            parts.append("\(receipt.gaps.count) gap(s) changed (\(listed.joined(separator: ", "))\(receipt.gaps.count > 3 ? ", …" : ""))")
        }
        // The same numbers the person sees (EditReceiptCounts): one definition of what changed and what is unverified.
        let counts = receipt.counts, changed = counts.changed
        var line: String
        if parts.isEmpty && changed == 0 {
            line = "No changes."
        } else {
            let head = changed > 0 ? "\(changed) change(s)" : "Changes"
            line = parts.isEmpty ? "\(head); nothing to fix found." : "\(head): \(parts.joined(separator: "; "))."
        }
        let spots = receipt.spots.count + receipt.moreSpots
        if spots > 0 { line += " \(spots) spot(s) to watch." }
        line += " Unchanged: \(receipt.unchanged.runs) run(s)."
        if counts.unverified > 0 { line += " Unverified: \(counts.unverified) part(s), see could_not_check." }
        if let ready = receipt.fixes?.ready, !ready.isEmpty { line += " \(ready.count) fix(es) ready, see fixes." }
        return line
    }
}

extension EditReceiptSummary {
    /// Seconds with a sign, to the millisecond: "+0.200", "-2.000".
    static func signed(_ value: Double) -> String { String(format: "%+.3f", value) }
    static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }
}

/// The receipt as JSON shows it: seconds to the millisecond, levels to a tenth of a dB.
enum EditReceiptRounding {
    static func rounded(_ receipt: EditReceipt) -> EditReceipt {
        var copy = receipt
        copy.words.lost = receipt.words.lost.map(passage)
        copy.words.added = receipt.words.added.map(passage)
        copy.words.clipped = receipt.words.clipped.map { var word = $0; word.at = ms(word.at); return word }
        copy.words.unknown = receipt.words.unknown.map { var item = $0; item.source = span(item.source); return item }
        copy.cuts = receipt.cuts.map { cut in
            var copy = cut
            copy.at = ms(cut.at)
            copy.outgoing = cut.outgoing.map(side)
            copy.incoming = cut.incoming.map(side)
            copy.clickHint = cut.clickHint.map { ClickHint(levelsDB: $0.levelsDB.map(db), lineDB: $0.lineDB) }
            return copy
        }
        copy.sync = receipt.sync.map { var item = $0; item.at = span(item.at); item.offsetBefore = ms(item.offsetBefore)
            item.offsetAfter = item.offsetAfter.map(ms); return item }
        copy.replacedSound = receipt.replacedSound.map { var item = $0; item.at = span(item.at); return item }
        copy.subtitles = receipt.subtitles.map { var item = $0; item.at = span(item.at); return item }
        copy.frameRate = receipt.frameRate.map { var item = $0; item.at = span(item.at); return item }
        copy.changes = receipt.changes.map { var item = $0; item.before = item.before.map(span); item.after = item.after.map(span)
            item.sourceBefore = item.sourceBefore.map(span); item.sourceAfter = item.sourceAfter.map(span)
            item.redrawn = item.redrawn.map { $0.map(span) }; return item }
        copy.moves = receipt.moves.map { var item = $0; item.before = span(item.before); item.after = span(item.after)
            item.shift = ms(item.shift); item.edges = item.edges.map(ms); return item }
        copy.gaps = receipt.gaps.map { var item = $0; item.at = span(item.at); item.before = ms(item.before); item.after = ms(item.after); return item }
        copy.items = receipt.items.map { var item = $0; item.before = item.before.map(span); item.after = item.after.map(span); return item }
        copy.moments = receipt.moments.map(EditMomentSpots.rounded)
        copy.spots = receipt.spots.map { Spot(from: ms($0.from), to: ms($0.to), reasons: $0.reasons, marks: $0.marks) }
        copy.fixes = receipt.fixes.map { fixes in
            ReceiptFixes(revision: fixes.revision,
                         ready: fixes.ready.map { var fix = $0; fix.at = ms(fix.at); fix.from = ms(fix.from); fix.to = ms(fix.to); return fix },
                         held: fixes.held.map { var held = $0; held.at = ms(held.at); return held })
        }
        return copy
    }

    static func ms(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
    static func db(_ value: Double) -> Double { (value * 10).rounded() / 10 }
    static func span(_ value: SourceSpan) -> SourceSpan { SourceSpan(start: ms(value.start), end: ms(value.end)) }

    static func passage(_ value: WordPassage) -> WordPassage {
        var copy = value
        copy.at = span(value.at)
        copy.source = span(value.source)
        return copy
    }

    static func side(_ value: CutSide) -> CutSide {
        var copy = value
        copy.at = ms(value.at)
        copy.sourceTime = ms(value.sourceTime)
        copy.levelDB = value.levelDB.map(db)
        copy.verdict = value.verdict.map { verdict in
            var rounded = verdict
            rounded.suggestedAt = verdict.suggestedAt.map(ms)
            rounded.suggestedSourceIn = verdict.suggestedSourceIn.map(ms)
            rounded.suggestedSourceOut = verdict.suggestedSourceOut.map(ms)
            return rounded
        }
        return copy
    }
}
