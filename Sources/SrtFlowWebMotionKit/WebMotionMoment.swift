import Foundation

// MARK: - A render's moments, as the helper reports them
//
// Owns: the value the result and the receipt carry for each moment (docs/plans/2026-12-18-code-shots.md, section 5.2). Does
// not own: the page contract and its rules (SrtFlowShared's `MotionMoments`), reading them from the page (the helper's clock).

/// One of a render's moments as the helper read it: a name the page chose, the frame it snapped to on the render's own grid
/// and that frame's time (docs/plans/2026-12-18-code-shots.md, section 5). The rules are SrtFlowShared's `MotionMoments`.
public struct WebMotionMoment: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var frame: Int
    public var time: Double

    public init(name: String, frame: Int, time: Double) {
        self.name = name
        self.frame = frame
        self.time = time
    }
}
