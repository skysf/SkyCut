import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - One media file's words, stored next to the project (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: the file `<project folder>/SkyCut/Words/<content hash>.json`: its own schema version, and entries per
// locale (a second language never overwrites the first), each with its covered source ranges and its words, the recognizer
// and its config version, and when each covered range was recognized. Two ways in (ProjectWordRanges). Fresh recognition
// (`merge`): a newly analysed range replaces the words whose midpoint falls in it and is recorded as covered, even when it had
// no words, except where a newer recognition covers it (a late write of an older one never erases newer words); the same word
// named on both sides of where two ranges meet is kept once. Words carried
// from another folder at Save As (`fill`) only fill what this file doesn't cover: a range it has, it keeps; the follow after
// the switch merges them by their own recognition times (`follow`: a tie keeps this file's). The times are stored exactly.
// An entry that doesn't match is kept beside. The edit receipt reads one entry per file (`assetWords`): the one that covers
// the most.
// What it doesn't: where and when files are written (ProjectWordStore), who writes them (ProjectWordIndexing).

struct ProjectWordFile: Codable, Equatable, Sendable {
    /// A file with another schema is not read (and never overwritten: a newer SkyCut wrote it).
    static let currentSchema = 1

    var schema: Int
    /// The media's content hash (EditContentHashes), the file's name.
    var hash: String
    var entries: [Entry]

    struct Entry: Codable, Equatable, Sendable {
        var locale: String
        var recognizer: String
        var configVersion: Int
        /// Media seconds analysed, with or without speech.
        var covered: [SourceRange]
        /// When each of `covered` was recognized (ProjectWordRanges); nil in a file written before: all at `updatedAt`.
        var coveredAt: [Date]?
        /// Media seconds.
        var words: [TimedWord]
        var updatedAt: Date

        func sameKind(as other: Entry) -> Bool {
            locale == other.locale && recognizer == other.recognizer && configVersion == other.configVersion
        }

        /// The transcript cache's entry for this media file (its fingerprint is per path; the words are the same).
        init(_ cache: TranscriptCacheEntry, at date: Date = Date()) {
            locale = cache.localeIdentifier
            recognizer = cache.transcriber
            configVersion = cache.configVersion
            covered = cache.covered
            words = cache.words
            updatedAt = date
        }

        init(locale: String, recognizer: String, configVersion: Int, covered: [SourceRange], words: [TimedWord], updatedAt: Date) {
            self.locale = locale
            self.recognizer = recognizer
            self.configVersion = configVersion
            self.covered = covered
            self.words = words
            self.updatedAt = updatedAt
        }
    }

    init(hash: String, entries: [Entry] = []) {
        schema = Self.currentSchema
        self.hash = hash
        self.entries = entries
    }

    /// Fresh recognition: into the entry of the same kind, each recognized stretch replacing only what no newer recognition
    /// covers (ProjectWordRanges: a late write of an older recognition never erases newer words), or beside the others.
    mutating func merge(_ incoming: Entry) {
        _ = take(incoming, arriving: .recognized)
    }

    /// What `other` (carried from another folder) knows and this file doesn't: an entry of another kind whole; of the same
    /// kind, only the ranges this one doesn't cover, with the words whose midpoint falls in them. Nothing here is replaced.
    /// Returns whether anything was added.
    @discardableResult
    mutating func fill(from other: ProjectWordFile) -> Bool {
        other.entries.reduce(false) { changed, incoming in take(incoming, arriving: .carried) || changed }
    }

    /// Save As's follow: what `other` (the old folder's file) recognized later than this file replaces what is here; a range
    /// recognized at the same time keeps this file's words.
    mutating func follow(_ other: ProjectWordFile) {
        for incoming in other.entries { _ = take(incoming, arriving: .followed) }
    }

    /// One entry in: the parts it may take (ProjectWordRanges) get its words, whose midpoint falls in them.
    private mutating func take(_ incoming: Entry, arriving: ProjectWordRanges.Arrival) -> Bool {
        guard let index = entries.firstIndex(where: { $0.sameKind(as: incoming) }) else {
            var entry = incoming
            ProjectWordRanges(incoming).write(to: &entry)
            entries.append(entry)
            return true
        }
        var ranges = ProjectWordRanges(entries[index])
        let taken = ranges.merge(ProjectWordRanges(incoming), arriving: arriving)
        guard !taken.isEmpty else { return false }
        func inside(_ word: TimedWord) -> Bool {
            let middle = (word.start + word.end) / 2
            return taken.contains { middle >= $0.start && middle < $0.end }
        }
        let kept = entries[index].words.filter { !inside($0) }
        // Where two recognized stretches meet, each recognizer hears part of the word across the seam and names it: the same
        // word within a few hundredths of a second on both sides is one word, the one already here (acceptance 13.5 item 7).
        func twin(_ word: TimedWord) -> Bool {
            let spelled = Self.spelled(word)
            return !spelled.isEmpty
                && kept.contains { $0.start <= word.end + Self.seamSlack && word.start <= $0.end + Self.seamSlack && Self.spelled($0) == spelled }
        }
        entries[index].words = (kept + incoming.words.filter { inside($0) && !twin($0) }).sorted { $0.start < $1.start }
        ranges.write(to: &entries[index])
        return true
    }

    /// How far apart the same word on both sides of a seam may be and still be one (seconds).
    static let seamSlack = 0.05

    /// A word as compared at a seam: its letters and digits, in lower case ("Ground." is "ground").
    static func spelled(_ word: TimedWord) -> String { word.text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The entry the receipt reads: the one covering the most media seconds (the newest on a tie), as plain values.
    var assetWords: AssetWords? {
        let best = entries.max { first, second in
            let a = first.covered.reduce(0) { $0 + $1.duration }, b = second.covered.reduce(0) { $0 + $1.duration }
            return a == b ? first.updatedAt < second.updatedAt : a < b
        }
        return best.map { entry in
            AssetWords(covered: entry.covered.map { SourceSpan(start: $0.start, end: $0.end) },
                       words: entry.words.map { IndexWord(text: $0.text, start: $0.start, end: $0.end, confidence: $0.confidence) })
        }
    }

    /// Recognition times are stored exactly, as Date's own number (seconds since 2001; seconds since 1970 round away the last
    /// bit of about half of today's times): written and read any number of times, an older recognition never passes for a
    /// newer one (Codex CXRCPT3 J, CXRCPT4 1). Files with ISO 8601 times, whole or fractional seconds, are still read.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .deferredToDate
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try container.decode(String.self)
            guard let date = (try? fractional.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an ISO 8601 time: \(text)")
            }
            return date
        }
        return decoder
    }

    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
