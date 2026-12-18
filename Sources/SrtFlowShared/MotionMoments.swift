import Foundation

// MARK: - A code shot's moments: what a page may declare, and how a render reads and combines them
//
// What it covers (docs/plans/2026-12-18-code-shots.md, sections 5.1, 5.2 and 7.8): the page contract's rules for
// `window.motion.moments` (names, how many, seconds inside the render, `hit` kept for SkyCut), snapping a declaration onto
// a render's frames, agreement between page instances and between attempts, the record's hit as a moment, the warning for a
// moment where the picture doesn't change, and a composite's moments (each part's source moments inside that part).
// What it doesn't: the frame grid. The adapter hands in "the first frame at or after a time" and "the time of a frame" (the
// helper on its render's own grid, `WebMotionRequest`), so this module never holds a second copy of FrameGrid. Reading the
// page (the helper's clock), where moments land on the timeline (MotionMomentTimes), what follows them (later commits).

/// One moment of a render: a name the page chose and the frame it falls on.
public struct MotionMoment: Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// The first frame the render draws at or after the declared second, on the render's own grid.
    public var frame: Int
    /// Page seconds: that frame's time (for `hit`, the record's raw hit, as placement uses it).
    public var time: Double

    public init(name: String, frame: Int, time: Double) {
        self.name = name
        self.frame = frame
        self.time = time
    }
}

public enum MotionMoments {
    /// At most this many moments in one page.
    public static let maxCount = 24
    public static let maxNameLength = 32
    /// SkyCut's own: the record's hit counts as a moment of this name; a page may not declare it.
    public static let hitName = "hit"

    /// `^[a-z][a-z0-9_]{0,31}$`.
    public static func isValidName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maxNameLength, isLower(first) else { return false }
        return bytes.allSatisfy { isLower($0) || (48...57).contains($0) || $0 == 95 }
    }

    private static func isLower(_ byte: UInt8) -> Bool { (97...122).contains(byte) }

    /// What a page declared.
    public enum Reading: Equatable, Sendable {
        /// Nothing (no `window.motion.moments`, or null).
        case none
        /// Name → page seconds, every one inside the render.
        case declared([String: Double])
        /// Why it can't be read: a render asked for in this call fails `frame_entry` with it; recovery treats it as no moments.
        case malformed(String)
    }

    /// Reads the page's declaration as the clock handed it over (JSON text after a round trip in the page; nil or "null" =
    /// none). `lastFrame` is the render's last frame and `lastTime` its time, `frameOf` the first frame at or after a time. A
    /// second past `lastTime` is refused before it is ever turned into a frame number (a huge one would not fit an Int:
    /// docs/bugfixes/2026-11-19-web-motion-huge-duration-quits-app.md).
    public static func read(json: String?, lastFrame: Int, lastTime: Double, frameOf: (Double) -> Int) -> Reading {
        guard let json, json != "null" else { return .none }
        let entries: [String: Second]
        do {
            entries = try JSONDecoder().decode([String: Second].self, from: Data(json.utf8))
        } catch {
            return .malformed("window.motion.moments must be an object of names and seconds, like { land: 1.5 }.")
        }
        guard entries.count <= maxCount else {
            return .malformed("window.motion.moments names \(entries.count) moments; at most \(maxCount) are allowed.")
        }
        var declared: [String: Double] = [:]
        for name in entries.keys.sorted() {
            guard name != hitName else {
                return .malformed("window.motion.moments may not name 'hit': SkyCut keeps that name for the clip's own hit.")
            }
            guard isValidName(name) else {
                return .malformed("The moment name '\(name.prefix(40))' is not allowed: use a lowercase letter, then up to "
                    + "\(maxNameLength - 1) lowercase letters, digits or underscores.")
            }
            guard let second = entries[name]?.value, second.isFinite else {
                return .malformed("The moment '\(name)' must be a number of seconds.")
            }
            guard second >= 0, second <= lastTime + 1e-6, frameOf(second) <= lastFrame else {
                return .malformed("The moment '\(name)' is at \(second) s, outside the render (0 s to its last frame).")
            }
            declared[name] = second
        }
        return .declared(declared)
    }

    /// A JSON value that is a number, and nothing else: JSONDecoder reads neither `true` nor `"1.5"` as a Double (the
    /// checks pin both), so a name with any other value is named in the message rather than failing the whole object.
    private struct Second: Decodable {
        let value: Double?

        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Double.self)
        }
    }

    /// The declared seconds on the render's frames, in frame order (then by name).
    public static func snap(_ declared: [String: Double], frameOf: (Double) -> Int, timeOf: (Int) -> Double) -> [MotionMoment] {
        declared.map { name, second in
            let frame = frameOf(second)
            return MotionMoment(name: name, frame: frame, time: timeOf(frame))
        }.sorted { ($0.frame, $0.name) < ($1.frame, $1.name) }
    }

    /// nil when two page instances declared exactly the same; else what differs, with both values (fails `same_twice`).
    public static func disagreement(_ first: [String: Double], _ second: [String: Double]) -> String? {
        for name in Set(first.keys).union(second.keys).sorted() where first[name] != second[name] {
            return "The moment '\(name)' is \(describe(first[name])) on one page instance and \(describe(second[name])) on "
                + "another: moments must come only from MOTION_PARAMS and MOTION_RENDER's size, fps and duration."
        }
        return nil
    }

    private static func describe(_ second: Double?) -> String { second.map { "at \($0) s" } ?? "missing" }

    /// nil when two attempts of one render (a step-down) put the same moments on the same frames; else what differs.
    public static func disagreement(_ first: [MotionMoment], _ second: [MotionMoment]) -> String? {
        let before = Dictionary(first.map { ($0.name, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(second.map { ($0.name, $0.frame) }, uniquingKeysWith: { a, _ in a })
        for name in Set(before.keys).union(after.keys).sorted() where before[name] != after[name] {
            let was = before[name].map { "frame \($0)" } ?? "missing"
            let now = after[name].map { "frame \($0)" } ?? "missing"
            return "The moment '\(name)' was at \(was) and is at \(now) when drawn with a simpler method: moments may not "
                + "depend on MOTION_RENDER.method."
        }
        return nil
    }

    /// The record's hit as a moment named `hit` when it is above 0: its raw second (as placement uses it) on `frame`.
    public static func withHit(_ moments: [MotionMoment], hit: Double, frame: Int) -> [MotionMoment] {
        guard hit > 0, hit.isFinite else { return moments }
        return (moments + [MotionMoment(name: hitName, frame: frame, time: hit)]).sorted { ($0.frame, $0.name) < ($1.frame, $1.name) }
    }

    /// Moments whose frame draws the same picture as the frame before ("the picture doesn't change at 'land'"): a warning only.
    public static func unchanged(_ moments: [MotionMoment], frameHashes: [String]) -> [MotionMoment] {
        moments.filter { $0.frame > 0 && $0.frame < frameHashes.count && frameHashes[$0.frame] == frameHashes[$0.frame - 1] }
    }

    /// One part of a composite movie: its frames and its source's moments.
    public struct PartMoments: Equatable, Sendable {
        public var frames: Range<Int>
        public var moments: [MotionMoment]

        public init(frames: Range<Int>, moments: [MotionMoment]) {
            self.frames = frames
            self.moments = moments
        }
    }

    public enum Composite: Equatable, Sendable {
        case moments([MotionMoment])
        /// Two parts give one name: refused.
        case twice(String)
    }

    /// A composite's moments: each part's source moments that fall inside that part; one name given twice is refused.
    public static func composite(_ parts: [PartMoments]) -> Composite {
        var taken: [String: MotionMoment] = [:]
        for part in parts {
            for moment in part.moments where part.frames.contains(moment.frame) {
                if let earlier = taken[moment.name], earlier != moment {
                    return .twice("Two parts of this shot both have a moment named '\(moment.name)' (frames \(earlier.frame) "
                        + "and \(moment.frame)): rename one, or render the whole shot.")
                }
                taken[moment.name] = moment
            }
        }
        return .moments(taken.values.sorted { ($0.frame, $0.name) < ($1.frame, $1.name) })
    }
}
