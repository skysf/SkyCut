import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - Which method each attempt of a render draws with, and stepping down
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 8.3, 7.2 and 7.7): for a page that names its methods (`<meta name="skycut-methods">`),
// the method of the next attempt — the best this Mac has (an explicit render), the one the movie was drawn with and below it (recovery,
// Render Again: never an upgrade), or exactly that one (drawing part of a shot); a failed attempt's method is not tried again in that
// render, and an attempt whose moments differ from the one before is refused (moments may not depend on the method); and what the clip
// records: the method used, the one the page wanted most and why not that one. A page without the tag gets no method, as always.
// Does not own: the capability (WebMotionCapabilities), the render and its key (WebMotionCache), the person's words.

struct WebMotionAttempts: Sendable {
    enum Policy: Sendable {
        /// An explicit render: the best method this Mac has.
        case best
        /// Recovery and Render Again: the method the movie was drawn with, or one below it.
        case recorded
        /// Drawing part of a shot: the method the kept frames were drawn with, nothing else (a capability failure refuses it).
        case recordedOnly
    }

    /// One attempt's method, what it is keyed by, and what the clip will say about it.
    struct Method: Sendable {
        let method: MotionMethod
        let adapter: String?
        /// The calibration that admits a `webgpu` attempt in the helper.
        let capability: WebMotionCapability
        let recorded: WebMotionClipMethod
    }

    /// The page's methods, best first; empty for a page without the tag.
    let declared: [MotionMethod]
    private let capability: WebMotionCapability?
    private let policy: Policy
    private let recorded: WebMotionClipMethod?
    private var failed: [MotionMethod: String] = [:]
    /// What the last failed attempt of this render said, and its kind (the cause a step-down records first).
    private var lastFailure: String?
    private var lastKind: WebMotionCapabilityFailure.Kind?
    /// The moments of the last attempt whose pages loaded: the next attempt must give the same.
    private(set) var moments: [WebMotionMoment]?

    init(_ record: WebMotionClipRecord, policy: Policy) async throws {
        self.policy = policy
        recorded = record.provenance?.method
        switch MotionMethods.declared(in: record.page) {
        case .none:
            (declared, capability) = ([], nil)
        case .malformed(let why):
            throw WebMotionRenderError.invalid([why])
        case .methods(let methods):
            declared = methods
            capability = try await WebMotionCapabilities.shared.current()
        }
    }

    /// The next attempt's method; nil for a page without the tag. Throws when no method is left to try.
    func next() throws -> Method? {
        guard let capability, let best = declared.first else { return nil }
        let available = WebMotionCapabilities.available(in: capability)
        let from: Int
        switch policy {
        case .best: from = 0
        case .recorded, .recordedOnly:
            from = recorded.flatMap { MotionMethod(rawValue: $0.used) }.flatMap { declared.firstIndex(of: $0) } ?? 0
        }
        let candidates = policy == .recordedOnly ? Array(declared[from...].prefix(1)) : Array(declared[from...])
        guard let chosen = candidates.first(where: { available.contains($0) && failed[$0] == nil }) else {
            let last = candidates.last.map { failed[$0] ?? WebMotionCapabilities.whyNot($0, in: capability) } ?? "no method is named"
            // The AI reads the text; the person reads the kind in their language (never a rendering API's name).
            throw WebMotionRenderError.noMethod(lastKind ?? .unavailable,
                                                "This page can't be drawn on this Mac with the methods it names: \(last)")
        }
        // Why not the page's best: what this render's last failed attempt said, else what the calibration said about the best, else (the
        // best is there, and this render keeps to the shot's method) what the movie recorded, only for the very step it recorded: the
        // same method wanted and the same one used (another page's cause isn't this one's: Codex CXSHOTS5 B8). With its kind when that
        // cause has one.
        var why: String?, kind: String?
        if chosen != best {
            if let lastFailure {
                (why, kind) = (lastFailure, lastKind?.rawValue)
            } else if !available.contains(best) {
                (why, kind) = (WebMotionCapabilities.whyNot(best, in: capability), WebMotionCapabilityFailure.Kind.unavailable.rawValue)
            } else if let recorded, recorded.used == chosen.rawValue {
                (why, kind) = recorded.wanted == best.rawValue ? (recorded.why, recorded.kind)
                    : ("The shot keeps the method its movie was drawn with.", nil)
            } else if let was = recorded.flatMap({ MotionMethod(rawValue: $0.used) }) {
                // Never an upgrade, and the movie's own method isn't here now.
                why = WebMotionCapabilities.whyNot(was, in: capability)
            }
        }
        return Method(method: chosen, adapter: WebMotionCapabilities.adapter(for: chosen, in: capability), capability: capability,
                      recorded: WebMotionClipMethod(used: chosen.rawValue, wanted: best.rawValue, why: why, kind: kind))
    }

    /// An attempt failed for its method: it isn't tried again, and its moments are what the next attempt must give. Throws when they
    /// differ from an earlier attempt's (moments may not depend on MOTION_RENDER.method), or when the policy allows no other method.
    mutating func failed(_ method: MotionMethod, _ failure: WebMotionCapabilityFailure) throws {
        failed[method] = failure.why
        lastFailure = failure.why
        lastKind = failure.kind
        try agree(failure.moments)
        if policy == .recordedOnly {
            throw WebMotionRenderError.capability(failure)
        }
    }

    /// Refuses moments that differ from the last attempt's; keeps them otherwise.
    mutating func agree(_ now: [WebMotionMoment]?) throws {
        if let differs = Self.disagreement(moments, now) { throw WebMotionRenderError.rendererFailed(differs) }
        moments = now ?? moments
    }

    /// What differs between an earlier attempt's moments and this one's (nil: the same, or one of them didn't load).
    static func disagreement(_ before: [WebMotionMoment]?, _ now: [WebMotionMoment]?) -> String? {
        guard let before, let now else { return nil }
        return MotionMoments.disagreement(shared(before), shared(now))
    }

    static func shared(_ moments: [WebMotionMoment]) -> [MotionMoment] {
        moments.map { MotionMoment(name: $0.name, frame: $0.frame, time: $0.time) }
    }
}
