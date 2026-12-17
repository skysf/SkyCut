import Foundation
import SrtFlowCore
import SrtFlowShared

// MARK: - One media file's words, stored next to the project (docs/plans/2026-12-17-edit-receipt.md section 5.1)
//
// What it covers: the file `<project folder>/SkyCut/Words/<content hash>.json`: its own schema version, and entries per
// locale (a second language never overwrites the first), each with its covered source ranges and its words, the recognizer
// and its config version. Merging an entry of the same locale, recognizer and config follows the transcript cache's one rule
// (`TranscriptCacheEntry.merge`, SrtFlowCore): a newly analysed range replaces the words whose midpoint falls in it and is
// recorded as covered, even when it had no words. An entry that doesn't match is kept beside. The edit receipt reads one
// entry per file (`assetWords`): the one that covers the most.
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

    /// Takes in `incoming`: into the entry of the same kind by the cache's rule, or beside the others.
    mutating func merge(_ incoming: Entry) {
        guard let index = entries.firstIndex(where: { $0.sameKind(as: incoming) }) else {
            entries.append(incoming)
            return
        }
        var cache = TranscriptCacheEntry(
            fingerprint: hash, localeIdentifier: incoming.locale, transcriber: incoming.recognizer,
            configVersion: incoming.configVersion, covered: entries[index].covered, words: entries[index].words
        )
        for range in TranscriptLedger.normalize(incoming.covered) {
            cache.merge(words: incoming.words.filter { word in
                let middle = (word.start + word.end) / 2
                return middle >= range.start && middle < range.end
            }, analyzed: range)
        }
        entries[index].covered = cache.covered
        entries[index].words = cache.words
        entries[index].updatedAt = max(entries[index].updatedAt, incoming.updatedAt)
    }

    /// Every entry of `other` taken in (a carried file merging into the one already there).
    mutating func merge(_ other: ProjectWordFile) {
        for entry in other.entries { merge(entry) }
    }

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

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
