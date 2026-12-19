import Foundation

// MARK: - An item tied to a code shot's moment, as the project keeps it
//
// What it covers (docs/plans/2026-12-18-code-shots.md, section 6.3): the stored tie of a clip, text, shape, filter or original
// subtitle line to one moment of one code shot. The item's anchor (a clip's own source second; a text's, shape's, filter's or
// line's seconds from its start) sits at the moment's timeline time plus `offset`; linkage rule 14 keeps it there when the shot is
// re-rendered, moved, trimmed, sped up or split. Lives here, beside `CueMeta`, so every check that compiles the timeline's model
// has it. Decoded leniently by its owners (a tie that doesn't read is no tie); written only when present (format 43).
// What it doesn't: the rules (SrtFlowShared's `MomentTies`, the App's `TimelineMomentFollow`), the moments (the shot's record).

public struct MomentTie: Hashable, Sendable, Codable {
    /// The code shot's clip.
    public var shot: UUID
    /// The moment's name (`MotionMoments.isValidName`).
    public var moment: String
    /// The item's own second that sits on the moment: a clip's source second, else seconds from the item's start.
    public var anchor: Double
    /// The anchor's timeline time minus the moment's (0: exactly on it).
    public var offset: Double

    /// The farthest an anchor or offset may be, in seconds (one day): a tie past it is never made and never read (Codex CXSHOTS4 C12).
    public static let bound = 86_400.0

    /// Whether the project keeps this tie as it is (finite, within `bound`, a named moment).
    public var isStorable: Bool {
        anchor.isFinite && offset.isFinite && abs(anchor) <= Self.bound && abs(offset) <= Self.bound && !moment.isEmpty && moment.utf8.count <= 64
    }

    public init(shot: UUID, moment: String, anchor: Double, offset: Double) {
        self.shot = shot
        self.moment = moment
        self.anchor = anchor
        self.offset = offset
    }

    private enum CodingKeys: String, CodingKey { case shot, moment, anchor, offset }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(shot: try c.decode(UUID.self, forKey: .shot), moment: try c.decode(String.self, forKey: .moment),
                  anchor: try c.decode(Double.self, forKey: .anchor), offset: try c.decode(Double.self, forKey: .offset))
        // A tie that can't place its item is no tie: its owner reads it as nil.
        guard isStorable else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "A moment tie out of range."))
        }
    }
}
