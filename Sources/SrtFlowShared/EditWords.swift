import Foundation

// MARK: - Words heard before and after (docs/plans/2026-12-17-edit-receipt.md section 4.4)
//
// What it covers: one frozen revision of the word index (`WordRevision`, used for both snapshots); which words a sound run
// plays (a word is heard when its raw midpoint, in media seconds, falls inside the run's source range: the existing midpoint
// convention, not the early estimated onsets subtitles use); words lost and added, counted per playback (a passage heard
// twice and cut once loses its words once), grouped into passages with their timeline times; and the heard spans no trusted
// word data covers ("unknown", as file and source range so `transcribe` can reach them, removed material included).
// Words in runs matched in order are unchanged and never looked at again. A word heard in a removed run and again in an
// added one (moved, swapped, re-trimmed around it) is neither lost nor added.
// What it doesn't: which word a cut splits (EditCuts.clipped, with the cut judge's verdict), the index's storage (the App).

/// One word of the word index, in its media's own seconds.
public struct IndexWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var confidence: Double?

    public init(text: String, start: Double, end: Double, confidence: Double? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }

    public var midpoint: Double { (start + end) / 2 }
}

/// What the index knows about one asset: the source ranges it covers (analysed, with or without speech) and its words.
public struct AssetWords: Codable, Equatable, Sendable {
    public var covered: [SourceSpan]
    /// Sorted by start.
    public var words: [IndexWord]

    public init(covered: [SourceSpan], words: [IndexWord]) {
        self.covered = covered.sorted { $0.start < $1.start }
        self.words = words.sorted { $0.start < $1.start }
    }
}

/// One frozen revision of the word index, by asset.
public struct WordRevision: Codable, Equatable, Sendable {
    /// Which revision (the App's own label: a counter, a digest).
    public var revision: String
    public var assets: [String: AssetWords]

    public init(revision: String, assets: [String: AssetWords]) {
        self.revision = revision
        self.assets = assets
    }

    public static let empty = WordRevision(revision: "none", assets: [:])
}

/// A stretch of lost or added words on one track.
public struct WordPassage: Codable, Equatable, Sendable {
    public var text: String
    public var words: Int
    /// Timeline seconds: before the round for lost words, after it for added ones.
    public var at: SourceSpan
    public var track: String
    public var clip: String
    public var file: String
    /// The media's own seconds.
    public var source: SourceSpan
}

/// Heard media that the index has no words for.
public struct UnknownWords: Codable, Equatable, Sendable {
    public var file: String
    public var asset: String
    public var source: SourceSpan
    /// "before" (removed material) or "after".
    public var side: String
}

/// Lost, added and unknown words.
public struct WordChanges: Equatable, Sendable {
    public var lost: [WordPassage]
    public var added: [WordPassage]
    public var unknown: [UnknownWords]
}

public enum EditWords {
    /// One word heard once: by which run (its key "track#index" on its side), at which timeline seconds.
    struct Heard {
        let asset: String
        let word: Int
        let track: EditTrackDiff
        let run: EditRun
        var key = ""
        let at: SourceSpan
    }

    public static func changes(_ diff: EditDiff, words: WordRevision) -> WordChanges {
        var lost: [Heard] = [], added: [Heard] = []
        var unknown: [UnknownWords] = []
        for track in diff.tracks where track.kind == .sound {
            // Settled only when the same playback stayed (a clip in common): a twin matched by content in another one's place
            // is not, so its words go through the lineage below (Codex CXRCPT2 F: [A, X, B] → [B, X] loses A's words, not B's).
            let settled = (track.unchanged + track.crossed).filter { track.before[$0.before].sharesPiece(with: track.after[$0.after]) }
            let settledBefore = Set(settled.map(\.before)), settledAfter = Set(settled.map(\.after))
            // A sound that carries no words (music, effects) leaves nothing unknown: nothing of it is transcribed (CXRCPT2 H).
            for (index, run) in track.before.enumerated() where run.isActive && !settledBefore.contains(index) {
                lost += heard(run, track: track, words: words).map { var item = $0; item.key = "\(track.track)#\(index)"; return item }
                if run.mayCarryWords { unknown += missing(run, side: "before", words: words) }
            }
            for (index, run) in track.after.enumerated() where run.isActive && !settledAfter.contains(index) {
                added += heard(run, track: track, words: words).map { var item = $0; item.key = "\(track.track)#\(index)"; return item }
                if run.mayCarryWords { unknown += missing(run, side: "after", words: words) }
            }
        }
        cancel(&lost, &added, lineage: EditLineage(diff))
        return WordChanges(lost: passages(lost, gap: diff.tolerances.passageGap, words: words),
                           added: passages(added, gap: diff.tolerances.passageGap, words: words),
                           unknown: merged(unknown))
    }

    /// The words a run plays: raw midpoint inside its source range.
    static func heard(_ run: EditRun, track: EditTrackDiff, words: WordRevision) -> [Heard] {
        guard let index = words.assets[run.asset] else { return [] }
        var result: [Heard] = []
        // Words are sorted by start and none is longer than a minute: search from a minute before the range.
        var position = firstIndex(in: index.words) { $0.start >= run.sourceStart - 60 }
        while position < index.words.count, index.words[position].start < run.sourceEnd {
            let word = index.words[position]
            if word.midpoint >= run.sourceStart, word.midpoint < run.sourceEnd {
                result.append(Heard(asset: run.asset, word: position, track: track, run: run,
                                    at: SourceSpan(start: run.timelineTime(atSource: word.start), end: run.timelineTime(atSource: word.end))))
            }
            position += 1
        }
        return result
    }

    /// The first index whose element satisfies `predicate` (which flips from false to true once along the array).
    static func firstIndex(in words: [IndexWord], where predicate: (IndexWord) -> Bool) -> Int {
        var low = 0, high = words.count
        while low < high {
            let middle = (low + high) / 2
            if predicate(words[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// The heard source range minus what the index covers, within the media: nothing past the file's end is asked for
    /// (Codex CXRCPT3 H: a 10.05 s run over a fully indexed 10 s file asked for 10–10.05 s).
    static func missing(_ run: EditRun, side: String, words: WordRevision) -> [UnknownWords] {
        let end = min(run.sourceEnd, run.mediaEnd ?? .infinity)
        var cursor = run.sourceStart
        var result: [UnknownWords] = []
        for covered in words.assets[run.asset]?.covered ?? [] where covered.end > cursor && covered.start < end {
            if covered.start > cursor { result.append(UnknownWords(file: run.file, asset: run.asset, source: SourceSpan(start: cursor, end: covered.start), side: side)) }
            cursor = max(cursor, covered.end)
        }
        if cursor < end - 1e-6 {
            result.append(UnknownWords(file: run.file, asset: run.asset, source: SourceSpan(start: cursor, end: end), side: side))
        }
        return result
    }

    /// A word heard as often after as before is neither lost nor added. A playback cancels against what it lives on in
    /// first (its own run, changed or moved: EditLineage), then the rest pair in time order. So when one of two repeats
    /// is deleted and the other changed, the loss is the deleted one's, never the survivor's (EditLineage).
    static func cancel(_ lost: inout [Heard], _ added: inout [Heard], lineage: EditLineage) {
        var cancelled: Set<Int> = []
        var keptLost: [Heard] = []
        var byWord: [String: [Int]] = [:]
        for (position, heard) in added.enumerated() { byWord["\(heard.asset)#\(heard.word)", default: []].append(position) }
        func take(_ heard: Heard, where allowed: (Heard) -> Bool) -> Bool {
            let word = "\(heard.asset)#\(heard.word)"
            guard let position = byWord[word]?.first(where: { !cancelled.contains($0) && allowed(added[$0]) }) else { return false }
            cancelled.insert(position)
            return true
        }
        var waiting: [Heard] = []
        for heard in lost.sorted(by: { $0.at.start < $1.at.start }) {
            let own = lineage.descendants[heard.key] ?? []
            if own.isEmpty || !take(heard, where: { own.contains($0.key) }) { waiting.append(heard) }
        }
        for heard in waiting where !take(heard, where: { !lineage.claimed.contains($0.key) || lineage.descendants[heard.key]?.contains($0.key) == true }) {
            keptLost.append(heard)
        }
        lost = keptLost
        added = added.enumerated().filter { !cancelled.contains($0.offset) }.map(\.element).sorted { $0.at.start < $1.at.start }
    }

    /// Consecutive words of one run, no further apart than `gap`, make one passage.
    static func passages(_ heard: [Heard], gap: Double, words: WordRevision) -> [WordPassage] {
        let ordered = heard.sorted { ($0.track.track, $0.at.start) < ($1.track.track, $1.at.start) }
        var groups: [[Heard]] = []
        for item in ordered {
            if let last = groups.last?.last, last.track.track == item.track.track, last.run.start == item.run.start,
               last.run.pieces == item.run.pieces, item.at.start - last.at.end <= gap {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }
        return groups.map { group in
            let texts = group.map { words.assets[$0.asset]?.words[$0.word].text ?? "" }
            let first = group[0], last = group[group.count - 1]
            let sourceStart = words.assets[first.asset]?.words[first.word].start ?? 0
            let sourceEnd = words.assets[last.asset]?.words[last.word].end ?? 0
            return WordPassage(text: joined(texts), words: group.count, at: SourceSpan(start: first.at.start, end: last.at.end),
                               track: first.track.name, clip: first.run.pieces[0], file: first.run.file,
                               source: SourceSpan(start: sourceStart, end: sourceEnd))
        }.sorted { $0.at.start < $1.at.start }
    }

    /// Unknown spans of one file and side, merged where they touch.
    static func merged(_ spans: [UnknownWords]) -> [UnknownWords] {
        var result: [UnknownWords] = []
        for span in spans.sorted(by: { ($0.side, $0.file, $0.source.start) < ($1.side, $1.file, $1.source.start) }) {
            if var last = result.last, last.side == span.side, last.asset == span.asset, span.source.start <= last.source.end + 1e-6 {
                last.source.end = max(last.source.end, span.source.end)
                result[result.count - 1] = last
            } else {
                result.append(span)
            }
        }
        return result
    }

    /// Words joined as they were said: a space between two words unless either side is CJK (no spaces there) or the next
    /// is punctuation.
    public static func joined(_ words: [String]) -> String {
        var text = ""
        for word in words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !word.isEmpty {
            if let last = text.unicodeScalars.last, let first = word.unicodeScalars.first,
               !isCJK(last), !isCJK(first), !CharacterSet.punctuationCharacters.contains(first) {
                text += " "
            }
            text += word
        }
        return text
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0xAC00...0xD7AF: return true
        default: return false
        }
    }
}
