import Foundation

// MARK: - How a composite movie's frames were made: parts, the encodes they came from, and drawing part of a shot again
//
// What it covers (docs/plans/2026-12-18-code-shots.md, sections 7.1, 7.3, 7.5 and 7.7): a recipe is the movie's frames
// in order, each part naming the encode its samples came from, and each encode naming the source (page) that drew it and
// its first frame. The first frame is where the encoder got its first picture, marked when the movie has alpha
// (`StoredAlpha.marked`), whether or not the movie still shows it; boundaries stay separate even where neighbouring parts
// share a source, so recovery reproduces every encode and its mark. Overlaying a range drawn with a new page, the caps,
// which kept frames a part render draws again at its seams, and how recovery draws each encode.
// What it doesn't: the pages themselves and their digests (the App's record keeps them, source 0 being its own newest page),
// keys, the movie (the helper encodes and joins). Frame numbers come from the adapters, on the movie's own grid.

public struct MotionRecipe: Codable, Equatable, Sendable {
    public struct Encode: Codable, Equatable, Sendable {
        /// 0 = the newest page (the record's own), 1… = the earlier ones, newest first.
        public var source: Int
        public var firstFrame: Int

        public init(source: Int, firstFrame: Int) {
            self.source = source
            self.firstFrame = firstFrame
        }
    }

    public struct Part: Codable, Equatable, Sendable {
        /// Frames `start..<end` of the movie.
        public var start: Int
        public var end: Int
        public var encode: Int

        public init(start: Int, end: Int, encode: Int) {
            self.start = start
            self.end = end
            self.encode = encode
        }

        public var frames: Range<Int> { start..<end }
    }

    public var frameCount: Int
    public var encodes: [Encode]
    public var parts: [Part]

    public init(frameCount: Int, encodes: [Encode], parts: [Part]) {
        self.frameCount = frameCount
        self.encodes = encodes
        self.parts = parts
    }

    public static let maxParts = 8
    public static let maxEarlierSources = 3
    public static let maxEarlierPageBytes = 1_048_576

    /// A movie drawn whole by the newest page: one encode from frame 0.
    public static func whole(frameCount: Int) -> MotionRecipe {
        MotionRecipe(frameCount: frameCount, encodes: [Encode(source: 0, firstFrame: 0)], parts: [Part(start: 0, end: frameCount, encode: 0)])
    }

    /// How many sources the recipe uses (0 = the newest). A recipe whose sources aren't all 0 ..< its encode count (a damaged or
    /// hostile record) counts none, so no range is ever built from one (Codex CXSHOTS3: a negative source trapped, a huge one
    /// allocated a set of that size); `problems()` names it.
    public var sourceCount: Int {
        guard !encodes.isEmpty, encodes.allSatisfy({ (0..<encodes.count).contains($0.source) }) else { return 0 }
        return (encodes.map(\.source).max() ?? -1) + 1
    }

    /// Everything that makes this not a recipe (empty = fine): parts in order, touching, covering 0..<frameCount; every encode
    /// used, its first frame at or before its first part; the sources numbered 0..<n, each used.
    public func problems() -> [String] {
        var found: [String] = []
        if frameCount < 1 { found.append("The recipe has no frame.") }
        var next = 0
        for part in parts {
            if part.start != next || part.end <= part.start { found.append("The parts don't cover the frames in order at frame \(next).") }
            if !encodes.indices.contains(part.encode) { found.append("A part names encode \(part.encode), which doesn't exist.") }
            next = part.end
        }
        if next != frameCount { found.append("The parts end at frame \(next), not at the movie's \(frameCount).") }
        for (index, encode) in encodes.enumerated() {
            let used = parts.filter { $0.encode == index }
            guard let first = used.first else {
                found.append("Encode \(index) gives no frame.")
                continue
            }
            if encode.firstFrame < 0 || encode.firstFrame > first.start {
                found.append("Encode \(index) starts at frame \(encode.firstFrame), after its first part.")
            }
        }
        if sourceCount == 0 || Set(encodes.map(\.source)) != Set(0..<sourceCount) {
            found.append("The recipe's sources aren't numbered from 0, one for each page it keeps.")
        }
        return found
    }

    public enum Refusal: Error, Equatable, Sendable {
        /// Not inside the movie.
        case outside
        /// No frame.
        case empty
        /// Every frame: that is a whole render.
        case whole
        /// The recipe itself isn't one (`problems()`): nothing is built on it.
        case broken

        public var message: String {
            switch self {
            case .outside: "The range is outside the shot."
            case .empty: "The range covers no frame."
            case .whole: "The range covers every frame: render the whole shot instead."
            case .broken: "The shot's recipe can't be read: render the whole shot."
            }
        }
    }

    /// The frames a range of page seconds draws: from the first frame at or after `from` to the first at or after `to`.
    public static func frames(from: Double, to: Double, frameCount: Int, frameOf: (Double) -> Int) -> Result<Range<Int>, Refusal> {
        guard from.isFinite, to.isFinite, from >= 0, from < to else { return .failure(.outside) }
        let lower = frameOf(from), upper = min(frameOf(to), frameCount)
        guard lower < frameCount else { return .failure(.outside) }
        guard lower < upper else { return .failure(.empty) }
        guard lower > 0 || upper < frameCount else { return .failure(.whole) }
        return .success(lower..<upper)
    }

    /// The recipe after drawing `range` with a new page: the new page becomes source 0 and its encode starts at the range's
    /// first frame; the parts outside it keep their encodes; encodes and sources that give no frame any more go.
    /// `sources[i]` names, for each source of the new recipe, the source it was before (nil: the new page).
    public struct Overlay: Equatable, Sendable {
        public var recipe: MotionRecipe
        public var sources: [Int?]
    }

    public func overlay(_ range: Range<Int>) -> Result<Overlay, Refusal> {
        guard problems().isEmpty else { return .failure(.broken) }
        guard range.lowerBound >= 0, range.upperBound <= frameCount else { return .failure(.outside) }
        guard !range.isEmpty else { return .failure(.empty) }
        guard range != 0..<frameCount else { return .failure(.whole) }
        // Encode 0 is the new one; the old ones follow, their sources one further on.
        var encodes = [Encode(source: 0, firstFrame: range.lowerBound)] + self.encodes.map { Encode(source: $0.source + 1, firstFrame: $0.firstFrame) }
        var parts: [Part] = [Part(start: range.lowerBound, end: range.upperBound, encode: 0)]
        for part in self.parts {
            if part.start < range.lowerBound { parts.append(Part(start: part.start, end: min(part.end, range.lowerBound), encode: part.encode + 1)) }
            if part.end > range.upperBound { parts.append(Part(start: max(part.start, range.upperBound), end: part.end, encode: part.encode + 1)) }
        }
        parts.sort { $0.start < $1.start }
        // Keep only the encodes still used, in their order, and the sources they draw with.
        let usedEncodes = encodes.indices.filter { index in parts.contains { $0.encode == index } }
        let encodeIndex = Dictionary(uniqueKeysWithValues: usedEncodes.enumerated().map { ($1, $0) })
        parts = parts.map { Part(start: $0.start, end: $0.end, encode: encodeIndex[$0.encode]!) }
        encodes = usedEncodes.map { encodes[$0] }
        let usedSources = Array(Set(encodes.map(\.source))).sorted()
        let sourceIndex = Dictionary(uniqueKeysWithValues: usedSources.enumerated().map { ($1, $0) })
        encodes = encodes.map { Encode(source: sourceIndex[$0.source]!, firstFrame: $0.firstFrame) }
        let recipe = MotionRecipe(frameCount: frameCount, encodes: encodes, parts: parts)
        return .success(Overlay(recipe: recipe, sources: usedSources.map { $0 == 0 ? nil : $0 - 1 }))
    }

    /// Why this recipe is past its caps (8 parts, 3 earlier pages, 1 MB of earlier pages), or nil. `pageBytes[i]` is the size
    /// of source i's page; source 0 (the newest) doesn't count.
    public func capProblem(pageBytes: [Int]) -> String? {
        if parts.count > Self.maxParts {
            return "Drawing that range would make \(parts.count) parts of this shot; at most \(Self.maxParts) are kept. Render the whole shot."
        }
        if sourceCount - 1 > Self.maxEarlierSources {
            return "Drawing that range would keep \(sourceCount - 1) earlier pages for this shot; at most \(Self.maxEarlierSources). Render the whole shot."
        }
        let earlier = pageBytes.dropFirst().prefix(max(0, sourceCount - 1)).reduce(0, +)
        if earlier > Self.maxEarlierPageBytes {
            return "The earlier pages this shot would keep take \(earlier / 1024) KB; at most \(Self.maxEarlierPageBytes / 1024) KB. Render the whole shot."
        }
        return nil
    }

    /// The kept frames a part render draws again next to `range` to check its seams: up to `perSide` on each side, inside the shot.
    public static func seamFrames(around range: Range<Int>, frameCount: Int, perSide: Int = 2) -> [Int] {
        let before = (max(0, range.lowerBound - perSide)..<range.lowerBound)
        let after = (range.upperBound..<min(frameCount, range.upperBound + perSide))
        return Array(before) + Array(after)
    }

    /// One encode as recovery draws it again: its source, its first frame (drawn and fed first, marked when the movie has
    /// alpha), the movie's frames it gives, and `leadIn` when the first frame isn't one of them (drawn, fed, not kept).
    public struct EncodePlan: Codable, Equatable, Sendable {
        public var source: Int
        public var firstFrame: Int
        public var frames: [Range<Int>]
        public var leadIn: Bool

        public init(source: Int, firstFrame: Int, frames: [Range<Int>], leadIn: Bool) {
            self.source = source
            self.firstFrame = firstFrame
            self.frames = frames
            self.leadIn = leadIn
        }
    }

    public func encodePlans() -> [EncodePlan] {
        encodes.enumerated().map { index, encode in
            let frames = parts.filter { $0.encode == index }.map(\.frames)
            return EncodePlan(source: encode.source, firstFrame: encode.firstFrame, frames: frames,
                              leadIn: !frames.contains { $0.contains(encode.firstFrame) })
        }
    }
}
