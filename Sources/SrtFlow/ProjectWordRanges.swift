import Foundation
import SrtFlowCore

// MARK: - When each covered stretch of a words entry was recognized, and how words come in (ProjectWordFile)
//
// What it covers: an entry's covered ranges each with the time they were recognized (`coveredAt`, aligned with `covered`;
// files written before it have one time for all: the entry's `updatedAt`). Fresh recognition of a range replaces only the
// parts of it no newer recognition covers, with the words whose midpoint falls in them; a carried file (Save As) only fills
// the parts nothing covers, and Save As's follow takes only what it recognized later (a tie keeps what is here). So a late
// write of an older recognition never erases newer words, whatever order the writes land in (Codex CXRCPT2 J), and an
// empty analysed range still counts as covered.
// What it doesn't: the file and its entries (ProjectWordFile), the store (ProjectWordStore).

struct ProjectWordRanges {
    struct Stamped {
        var range: SourceRange
        var at: Date
    }

    /// How incoming stretches meet the ones here.
    enum Arrival {
        /// Fresh recognition: takes what nothing recognized later covers (a tie takes it).
        case recognized
        /// Save As's follow: takes only what it recognized later than this file; a tie keeps what is here, so times that
        /// collide (whole seconds in older files) never let the old folder erase the new one's words (Codex CXRCPT4 1).
        case followed
        /// A carry: fills only what nothing covers.
        case carried
    }

    private(set) var items: [Stamped]

    init(_ entry: ProjectWordFile.Entry) {
        let stamps = entry.coveredAt.flatMap { $0.count == entry.covered.count ? $0 : nil }
            ?? Array(repeating: entry.updatedAt, count: entry.covered.count)
        items = zip(entry.covered, stamps).map { Stamped(range: $0, at: $1) }.sorted { $0.range.start < $1.range.start }
    }

    /// The parts of `range`, recognized `at`, that no stretch here keeps from this arrival.
    private func open(_ range: SourceRange, at: Date, arriving: Arrival) -> [SourceRange] {
        let blocking = items.filter { arriving == .carried || $0.at > at || (arriving == .followed && $0.at == at) }.map(\.range)
        return TranscriptLedger.gaps(desired: [range], covered: TranscriptLedger.normalize(blocking)).filter { $0.duration > 0.001 }
    }

    /// Takes `part` at `at` in place of whatever covered it.
    private mutating func take(_ part: SourceRange, at: Date) {
        var kept: [Stamped] = []
        for item in items {
            if item.range.end <= part.start || item.range.start >= part.end { kept.append(item); continue }
            if item.range.start < part.start { kept.append(Stamped(range: SourceRange(start: item.range.start, end: part.start), at: item.at)) }
            if item.range.end > part.end { kept.append(Stamped(range: SourceRange(start: part.end, end: item.range.end), at: item.at)) }
        }
        kept.append(Stamped(range: part, at: at))
        // Neighbours recognized at the same time join back into one stretch.
        var joined: [Stamped] = []
        for item in kept.sorted(by: { $0.range.start < $1.range.start }) {
            if let last = joined.last, last.at == item.at, item.range.start <= last.range.end + 0.001 {
                joined[joined.count - 1].range = SourceRange(start: last.range.start, end: max(last.range.end, item.range.end))
            } else {
                joined.append(item)
            }
        }
        items = joined
    }

    /// Each incoming stretch replaces the parts of it its arrival may take (`Arrival`). Returns the parts taken, whose words
    /// the caller swaps.
    mutating func merge(_ incoming: ProjectWordRanges, arriving: Arrival) -> [SourceRange] {
        var taken: [SourceRange] = []
        for item in incoming.items {
            for part in open(item.range, at: item.at, arriving: arriving) {
                take(part, at: item.at)
                taken.append(part)
            }
        }
        return taken
    }

    func write(to entry: inout ProjectWordFile.Entry) {
        entry.covered = items.map(\.range)
        entry.coveredAt = items.map(\.at)
        entry.updatedAt = items.map(\.at).max() ?? entry.updatedAt
    }
}
