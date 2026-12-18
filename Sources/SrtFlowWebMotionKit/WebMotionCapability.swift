import Foundation

// MARK: - What this Mac's WebView can draw with, and why a render couldn't
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 8.1–8.4): what the helper's calibration run measured (the secure
// origin's proof under the production lock, WebGPU and WebGL2 with their adapters' identities) and the failure a render
// reports when the method it was given can't draw here (a capability failure, not the page's fault: SkyCut steps down).
// Does not own: measuring (the helper's `CapabilityRun`), caching it or choosing a method (SkyCut, `MotionMethods`), the
// person's words for any of it (they never name an API).

/// What a calibration run found on one macOS build, WebKit and Mac.
public struct WebMotionCapability: Codable, Equatable, Sendable {
    /// Whether a document loads at the secure origin under the unchanged locks and adds nothing but the GPU (section 8.1).
    public var secureOrigin: Proof
    public var webgpu: Method
    public var webgl2: Method
    /// What it was measured on: the cache key, with the renderer version.
    public var macOSBuild: String
    public var webKit: String
    public var machine: String

    public init(secureOrigin: Proof, webgpu: Method, webgl2: Method, macOSBuild: String, webKit: String, machine: String) {
        self.secureOrigin = secureOrigin
        self.webgpu = webgpu
        self.webgl2 = webgl2
        self.macOSBuild = macOSBuild
        self.webKit = webKit
        self.machine = machine
    }

    public struct Proof: Codable, Equatable, Sendable {
        public var proven: Bool
        /// Why not, in plain English (for the record and the AI).
        public var why: String?
        /// What the page saw: the navigations the delegate decided, the origin, and what the secure context added.
        public var details: [String]

        public init(proven: Bool, why: String?, details: [String]) {
            self.proven = proven
            self.why = why
            self.details = details
        }
    }

    public struct Method: Codable, Equatable, Sendable {
        public var available: Bool
        public var why: String?
        /// The adapter's identity (vendor, architecture, device, description and a digest of its features and limits): part
        /// of a movie's key, so a movie drawn on another GPU never shares a file.
        public var adapter: String?

        public init(available: Bool, why: String?, adapter: String?) {
            self.available = available
            self.why = why
            self.adapter = adapter
        }
    }
}

/// The method a render was given can't draw here: the graphics device was lost, ran out of memory, has no adapter, or a
/// WebGL context was lost. SkyCut tries the next method in a new run once this helper and its WebKit processes are gone.
public struct WebMotionCapabilityFailure: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The method isn't there at all (no WebGPU, no WebGL2 context).
        case unavailable
        case noAdapter = "no_adapter"
        case deviceLost = "device_lost"
        case outOfMemory = "out_of_memory"
        case contextLost = "context_lost"
    }

    /// The method that failed (`MotionMethod`'s raw value).
    public var method: String
    public var kind: Kind
    /// What was seen, in plain English (for the record; the person sees the kind in their own words).
    public var why: String
    /// The moments this attempt's pages loaded with (nil when they never loaded): the next attempt must give the same, so SkyCut
    /// compares them (`MotionMoments.disagreement`; Codex CXSHOTS3 B7).
    public var moments: [WebMotionMoment]?

    public init(method: String, kind: Kind, why: String, moments: [WebMotionMoment]? = nil) {
        self.method = method
        self.kind = kind
        self.why = why
        self.moments = moments
    }
}

/// What the helper is asked to do.
public enum WebMotionTask: String, Codable, Sendable {
    /// Draw the page into a movie.
    case render
    /// Measure this Mac's WebView (`WebMotionCapability`); no page of the caller's is loaded and no movie is written.
    case calibrate
}
