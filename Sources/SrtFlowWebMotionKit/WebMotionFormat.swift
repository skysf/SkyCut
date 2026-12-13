import Foundation

// MARK: - Which movie a page becomes: HEVC when every frame is opaque, ProRes 4444 when one isn't
//
// Owns: what a caller may ask for (`WebMotionFormatRequest`), what was written and why (`WebMotionMovieReport`, plain facts: whoever
// answers words them), and the alpha from which a frame counts as opaque.
// Why (2026-12-13, docs/plans/2026-12-13-motion-files.md): ProRes 4444 takes about 33 MB per second whatever is on the screen; opaque
// pages in HEVC take a quarter of it and look the same in the film. Real transparency stays ProRes 4444: HEVC written here has no alpha.
// Does not own: encoding (the helper's `FrameEncoder`), the 10-bit conversion (`WebMotionTenBit`).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 8.

/// What the caller wants the movie to be.
public enum WebMotionFormatRequest: String, Codable, CaseIterable, Sendable, Equatable {
    /// SkyCut decides from the frames.
    case auto
    /// The caller takes the page for opaque. Writes the same movie as `auto`: a page that turns out see-through still becomes ProRes 4444,
    /// or its clear parts would turn black.
    case hevc
    /// ProRes 4444 whatever the frames are (a clip that will be enlarged a lot, keyed or graded hard).
    case prores4444

    public var allowsHEVC: Bool { self != .prores4444 }
}

public enum WebMotionMovieFormat: String, Codable, Sendable, Equatable {
    /// 10-bit 4:2:0, every frame whole, no alpha.
    case hevc
    /// With premultiplied alpha; an opaque page has no alpha channel in the file.
    case prores4444
}

/// The movie a render wrote. Stored in the receipt beside the movie; a receipt without it is from before 2026-12-13: ProRes 4444.
public struct WebMotionMovieReport: Codable, Sendable, Equatable {
    public var format: WebMotionMovieFormat
    /// The time of the first frame with a see-through pixel; nil when every frame is opaque.
    public var clearAt: Double?
    /// Why an opaque page that could have been HEVC is ProRes 4444: what the encoder said. nil otherwise.
    public var hevcProblem: String?

    public init(format: WebMotionMovieFormat, clearAt: Double? = nil, hevcProblem: String? = nil) {
        self.format = format
        self.clearAt = clearAt
        self.hevcProblem = hevcProblem
    }
}

extension WebMotionPixels {
    /// A frame whose lowest alpha is at least this is opaque. 254, not 255: half-clear layers over an opaque fill round to 254 in
    /// WebKit's 8-bit blending (28 of 30 stored pages once marked transparent were that, in every frame). One level is invisible; taking
    /// such a page for transparent made its movie a third bigger and its export slower.
    public static let opaqueAlpha: UInt8 = 254
}
