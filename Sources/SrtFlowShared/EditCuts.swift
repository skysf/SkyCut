import Foundation

// MARK: - The cuts a round made, their verdicts, the click hint and the words they split (plan sections 4.4, 4.5)
//
// What it covers: every exposed edge on an audible track that this round created or moved: the boundary between two runs
// (a seam by that track's own rule), a head or tail next to a gap, and the film's start and end. An edge stays out when the
// same material met the same way before (that run end against that run start, or against silence, with the same fades),
// wherever it sits now, each edge before standing for one edge after: a ripple delete makes one new cut, a film end that
// only moved earlier is not judged again, a passage cut inside a word and then duplicated makes one more. A join inside one
// continuous stretch of a file (the same file going on from the same second) is no cut at all: nothing is cut out there.
// The App judges each side with the cut judge `cut_speech` and `listen cuts=true` use, and reads the level next to it; the
// verdict values are here (`CutVerdict`), so is the click rule: a hard edge (no fade, no transition) is a click hint when
// either side is louder than the line next to it. A hint, never proof; the receipt gives the levels. Then the words a cut
// splits, each once per cut: on speech "clipped"; on a quiet spot, other sound, the file's own edge or without a measured
// verdict "maybe clipped"; only a measured pause is clean. And the words around each new side the index doesn't cover.
// What it doesn't: measuring (the App's CutVerdictAdapter), which words are heard (EditWords).

/// A verdict on one side of a cut, from the cut judge (the App's `AICutCheck.side` and `speechJudged`).
public struct CutVerdict: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case inPause = "in_pause"
        case quietSpot = "quiet_spot"
        case onSpeech = "on_speech"
        case onSound = "on_sound"
        case fileEdge = "file_edge"
        /// Not measured (levels not ready, no sound): never clean.
        case unverified
    }

    public var kind: Kind
    /// The word it cuts into, when the judge names one.
    public var word: String?
    public var why: String?
    /// Where the judge would cut instead: timeline seconds (frame-aligned by the App), and the clip's own source seconds as
    /// edit_clip takes them, under the name every SkyCut tool uses: `suggested_source_in` on an incoming side (the clip's
    /// head), `suggested_source_out` on an outgoing side (its tail).
    public var suggestedAt: Double?
    public var suggestedSourceIn: Double?
    public var suggestedSourceOut: Double?
    /// The suggestion lies inside a measured pause (not just the quietest moment, nor "no pause near it"): only such a move is
    /// offered as a fix (EditFixes).
    public var suggestedInPause: Bool?
    /// The suggestion in the media's own seconds (the identity's: an upscaled clip's original), for the fixes; not in the JSON.
    public var suggestedMediaTime: Double?

    public init(kind: Kind, word: String? = nil, why: String? = nil, suggestedAt: Double? = nil, suggestedSourceIn: Double? = nil,
                suggestedSourceOut: Double? = nil, suggestedInPause: Bool? = nil, suggestedMediaTime: Double? = nil) {
        self.kind = kind
        self.word = word
        self.why = why
        self.suggestedAt = suggestedAt
        self.suggestedSourceIn = suggestedSourceIn
        self.suggestedSourceOut = suggestedSourceOut
        self.suggestedInPause = suggestedInPause
        self.suggestedMediaTime = suggestedMediaTime
    }

    private enum CodingKeys: String, CodingKey {
        case kind, word, why, suggestedAt, suggestedSourceIn, suggestedSourceOut, suggestedInPause
    }

    /// Only a pause from measured levels is clean (section 4.7). The file's own edge is not: nothing was cut there, but
    /// nothing measured says the sound there is quiet (the judge calls a cut within one frame of it the file's edge).
    public var isClean: Bool { kind == .inPause }
}

/// One side of a cut: the run ending there (outgoing) or starting there (incoming).
public struct CutSide: Codable, Equatable, Sendable {
    public var clip: String
    public var asset: String
    public var file: String
    /// Timeline seconds of this side's edge.
    public var at: Double
    /// The media's own seconds at the edge.
    public var sourceTime: Double
    public var edge: SnapshotEdge
    /// Its run's sound role and media length (words are needed only around a side that may carry them, and only inside the file).
    public var role: String?
    public var mediaEnd: Double?
    /// Filled by the App.
    public var verdict: CutVerdict?
    /// The loudest sound in the click window next to the edge (dBFS), read from the media; filled by the App.
    public var levelDB: Double?
}

/// One exposed edge this round created or moved.
public struct EditCut: Codable, Equatable, Sendable {
    public enum Place: String, Codable, Sendable {
        case between
        case gap
        case filmStart = "film_start"
        case filmEnd = "film_end"
    }

    public var track: String
    public var trackName: String
    public var at: Double
    public var place: Place
    public var outgoing: CutSide?
    public var incoming: CutSide?

    public var sides: [CutSide] { [outgoing, incoming].compactMap { $0 } }
}

/// The click rule's answer for one cut.
public struct ClickHint: Codable, Equatable, Sendable {
    public var levelsDB: [Double]
    public var lineDB: Double
}

/// A word a cut splits.
public struct ClippedWord: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case clipped
        case maybeClipped = "maybe_clipped"
    }

    public var state: State
    public var word: String
    public var clip: String
    /// Timeline seconds of the cut.
    public var at: Double
    public var verdict: CutVerdict.Kind
}

public enum EditCuts {
    /// The edges this round created or moved, on every sound track, in timeline order.
    public static func exposed(_ diff: EditDiff) -> [EditCut] {
        var cuts: [EditCut] = []
        for track in diff.tracks where track.kind == .sound {
            cuts += exposed(track, diff: diff)
        }
        return cuts.sorted { ($0.at, $0.track) < ($1.at, $1.track) }
    }

    /// One track's new edges. An edge is old when the same material met the same way before: the same run end against the
    /// same run start (a seam), or against silence (a gap, the film's start or end), wherever it sits now. So a ripple delete
    /// makes one new cut, and the film's end that only moved earlier is not judged again.
    static func exposed(_ track: EditTrackDiff, diff: EditDiff) -> [EditCut] {
        let epsilon = diff.tolerances.epsilon, length = diff.after.output.length
        let seam = diff.after.track(track.track)?.seam ?? .touching, seamBefore = diff.before.track(track.track)?.seam ?? seam
        var known = EdgeIndex(edges(of: track.before, seam: seamBefore), epsilon: epsilon)
        var cuts: [EditCut] = []
        for edge in edges(of: track.after, seam: seam) where !continuous(edge, epsilon: epsilon) && !known.consume(edge) {
            let place: EditCut.Place
            if edge.outgoing != nil, edge.incoming != nil {
                place = .between
            } else if let incoming = edge.incoming, incoming.start <= epsilon {
                place = .filmStart
            } else if let outgoing = edge.outgoing, outgoing.end >= length - epsilon {
                place = .filmEnd
            } else {
                place = .gap
            }
            cuts.append(EditCut(track: track.track, trackName: track.name, at: edge.incoming?.start ?? edge.outgoing?.end ?? 0,
                                place: place, outgoing: edge.outgoing.map { side($0, atEnd: true) },
                                incoming: edge.incoming.map { side($0, atEnd: false) }))
        }
        return cuts
    }

    /// Every exposed edge of a track's heard runs: a seam (both sides), or a run's end or start next to silence.
    static func edges(of runs: [EditRun], seam: SeamRule) -> [Edge] {
        let active = runs.filter(\.isActive)
        var result: [Edge] = []
        for (position, run) in active.enumerated() {
            let previous = position > 0 ? active[position - 1] : nil
            if let previous, seam.isSeam(gap: run.start - previous.end) {
                result.append(Edge(outgoing: previous, incoming: run))
            } else {
                if let previous { result.append(Edge(outgoing: previous, incoming: nil)) }
                result.append(Edge(outgoing: nil, incoming: run))
            }
            if position == active.count - 1 { result.append(Edge(outgoing: run, incoming: nil)) }
        }
        return result
    }

    struct Edge {
        let outgoing: EditRun?
        let incoming: EditRun?
    }

    /// The same file going on from the same second across the join (a split that kept a setting apart): nothing is cut out.
    static func continuous(_ edge: Edge, epsilon: Double) -> Bool {
        guard let outgoing = edge.outgoing, let incoming = edge.incoming else { return false }
        return outgoing.asset == incoming.asset && outgoing.speed == incoming.speed
            && abs(outgoing.sourceEnd - incoming.sourceStart) <= epsilon
    }

    /// The edges before the round, found by their material (which assets meet, at which of their own seconds, with which
    /// fades and transitions): each stands for one edge after the round, so a repeat of an edge is a new one.
    struct EdgeIndex {
        private var byAssets: [String: [(time: Double, other: Double?, used: Bool)]] = [:]
        private let epsilon: Double

        init(_ edges: [Edge], epsilon: Double) {
            self.epsilon = epsilon
            for edge in edges {
                let times = Self.times(edge)
                byAssets[Self.key(edge), default: []].append((times.time, times.other, false))
            }
            for key in byAssets.keys { byAssets[key]?.sort { $0.time < $1.time } }
        }

        /// Whether `edge` met the same way before; the edge before it matches is used up.
        mutating func consume(_ edge: Edge) -> Bool {
            let key = Self.key(edge)
            guard let list = byAssets[key] else { return false }
            let wanted = Self.times(edge)
            var low = 0, high = list.count
            while low < high {
                let middle = (low + high) / 2
                if list[middle].time < wanted.time - epsilon { low = middle + 1 } else { high = middle }
            }
            while low < list.count, list[low].time <= wanted.time + epsilon {
                let same: Bool
                switch (list[low].other, wanted.other) {
                case (nil, nil): same = true
                case let (known?, sought?): same = abs(known - sought) <= epsilon
                default: same = false
                }
                if same, !list[low].used {
                    byAssets[key]?[low].used = true
                    return true
                }
                low += 1
            }
            return false
        }

        /// The assets that meet and how each side's edge is shaped (fade, transition, kind, effect).
        private static func key(_ edge: Edge) -> String {
            func shape(_ side: SnapshotEdge?) -> String {
                side.map { "\($0.fade),\($0.transition),\($0.kind),\($0.effect)" } ?? "-"
            }
            return "\(edge.outgoing?.asset ?? "-")|\(edge.incoming?.asset ?? "-")|\(shape(edge.outgoing?.tail))|\(shape(edge.incoming?.head))"
        }
        /// The outgoing run's source end (or the incoming start when there is none), and the incoming start beside it.
        private static func times(_ edge: Edge) -> (time: Double, other: Double?) {
            if let outgoing = edge.outgoing { return (outgoing.sourceEnd, edge.incoming?.sourceStart) }
            return (edge.incoming?.sourceStart ?? 0, nil)
        }
    }

    static func side(_ run: EditRun, atEnd: Bool) -> CutSide {
        CutSide(clip: atEnd ? run.pieces[run.pieces.count - 1] : run.pieces[0], asset: run.asset, file: run.file,
                at: atEnd ? run.end : run.start, sourceTime: atEnd ? run.sourceEnd : run.sourceStart,
                edge: atEnd ? run.tail : run.head, role: run.role, mediaEnd: run.mediaEnd, verdict: nil, levelDB: nil)
    }

    /// A hard edge (no fade or transition on any side) where a side is louder than the line next to it. nil when the edge is
    /// soft, or a side's level was not read (no hint either way).
    public static func clickHint(_ cut: EditCut, tolerances: EditTolerances) -> ClickHint? {
        guard !cut.sides.isEmpty, cut.sides.allSatisfy({ $0.edge.isNeutral }) else { return nil }
        let levels = cut.sides.compactMap(\.levelDB)
        guard levels.count == cut.sides.count, levels.contains(where: { $0 > tolerances.clickLineDB }) else { return nil }
        return ClickHint(levelsDB: levels, lineDB: tolerances.clickLineDB)
    }

    /// The words each side of each cut splits (a raw word span around the side's media second), with the judge's verdict on
    /// that side as it is (never a suggestion's). Only a measured pause clips nothing; the file's own edge is checked by
    /// the word times like any unmeasured side. A word split on both sides of one cut is named once (the clipped verdict
    /// wins), its text trimmed.
    public static func clipped(_ cuts: [EditCut], words: WordRevision) -> [ClippedWord] {
        var result: [ClippedWord] = []
        for cut in cuts {
            var named: [String: Int] = [:]
            for side in cut.sides {
                guard let index = words.assets[side.asset] else { continue }
                let verdict = side.verdict?.kind ?? .unverified
                let state: ClippedWord.State
                switch verdict {
                case .inPause: continue
                case .onSpeech: state = .clipped
                case .quietSpot, .onSound, .fileEdge, .unverified: state = .maybeClipped
                }
                let first = EditWords.firstIndex(in: index.words) { $0.start >= side.sourceTime - 60 }
                for word in index.words[first...].prefix(while: { $0.start < side.sourceTime })
                where word.start < side.sourceTime && side.sourceTime < word.end {
                    let found = ClippedWord(state: state, word: word.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                            clip: side.clip, at: side.at, verdict: verdict)
                    let identity = "\(side.asset)#\(word.start)"
                    if let earlier = named[identity] {
                        if state == .clipped { result[earlier] = found }
                    } else {
                        named[identity] = result.count
                        result.append(found)
                    }
                }
            }
        }
        return result
    }

    /// The source seconds around each new side (`reach` before and after its media second, inside the file) that the index
    /// doesn't cover: a word there could be cut by it, so the receipt's transcription reads them and the summary says when it
    /// couldn't. Sounds that carry no words (music, effects: `role`) need none (Codex CXRCPT2 H).
    public static func uncoveredEdges(_ cuts: [EditCut], words: WordRevision, reach: Double) -> [UnknownWords] {
        var result: [UnknownWords] = []
        for cut in cuts {
            for side in cut.sides where EditRun.wordless(side.role) == false {
                let window = SourceSpan(start: max(0, side.sourceTime - reach), end: min(side.sourceTime + reach, side.mediaEnd ?? .infinity))
                guard window.end > window.start + 1e-6 else { continue }
                var cursor = window.start
                for covered in words.assets[side.asset]?.covered ?? [] where covered.end > cursor && covered.start < window.end {
                    if covered.start > cursor {
                        result.append(UnknownWords(file: side.file, asset: side.asset, source: SourceSpan(start: cursor, end: covered.start), side: "after"))
                    }
                    cursor = max(cursor, covered.end)
                }
                if cursor < window.end - 1e-6 {
                    result.append(UnknownWords(file: side.file, asset: side.asset, source: SourceSpan(start: cursor, end: window.end), side: "after"))
                }
            }
        }
        return result
    }
}
