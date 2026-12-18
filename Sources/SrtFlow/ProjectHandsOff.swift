import Foundation

// MARK: - The hands-off ranges as the project file keeps them (format 42; edit receipt plan section 8)
//
// What it covers: the media the person changed by hand in this project, which no automatic fix may touch: each range an
// asset (the media's content identity, or "path:…" when it was not known yet), the file it was then, and a stretch of the
// media's own seconds. Stored beside the timeline (key `handsOff`, omitted when empty), never inside it: undo never takes a
// range back, and a range outlives the edit that made it (an edit undone by hand can be redone). Read leniently, but never to
// the person's loss: a missing key is none (an older file); a range (or the whole key) that can't be read becomes `everything`,
// which can't be placed and so holds back every fix, and is written back as it is: a damaged file never opens the way for a fix.
// Older writers would drop the key and let a later fix touch the person's work, so it raised the format to 42
// (VideoEditFormatVersion.swift).
// What it doesn't: what an edit touched (SrtFlowShared's EditHandsOff), when ranges are recorded (HandsOffRecorder).

struct ProjectHandsOff: Codable, Equatable, Sendable {
    struct Range: Codable, Equatable, Hashable, Sendable {
        var asset: String
        var file: String
        /// The media's own seconds.
        var start: Double
        var end: Double
    }

    /// Stands for a range that could not be read: no asset, so it meets every asset over all its seconds.
    static let everything = Range(asset: "", file: "", start: 0, end: 1e9)

    /// Their key in the project file (VideoEditProjectFile's coding key). They name media but use none: whoever looks in a project file
    /// for the media it uses reads past them (ProjectMotionUse; the motion check pins the key).
    static let fileKey = "handsOff"

    var ranges: [Range] = []

    init(ranges: [Range] = []) {
        self.ranges = ranges
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A key without its ranges is damaged too (`handsOff: {}`, Codex CXRCPT5): never no protection.
        guard c.contains(.ranges), let read = try? c.decode([Lenient].self, forKey: .ranges) else {
            ranges = [Self.everything]
            return
        }
        ranges = read.map { $0.range ?? Self.everything }
    }

    var isEmpty: Bool { ranges.isEmpty }

    /// v42 keeps the hands-off ranges (`handsOff` beside the timeline, 2026-12-18, omitted when empty): the media the person changed
    /// by hand, which no automatic fix of the edit receipt may touch. An older writer would drop them and let a later fix touch the
    /// person's work (edit receipt plan section 8; the registry: VideoEditFormatVersion.swift).
    var requiresFormatVersion42: Bool { !isEmpty }

    /// One stored range, or nil when it can't be read as one.
    private struct Lenient: Decodable {
        let range: Range?

        init(from decoder: Decoder) throws {
            guard let range = try? Range(from: decoder), range.start.isFinite, range.end.isFinite, range.start >= 0,
                  range.end >= range.start else {
                self.range = nil
                return
            }
            self.range = range
        }
    }
}
