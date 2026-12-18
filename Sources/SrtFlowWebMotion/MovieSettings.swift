import AVFoundation
import CoreVideo
import Foundation
import SrtFlowWebMotionKit
import VideoToolbox

// MARK: - What the two movie formats are, for AVAssetWriter
//
// Owns: the output settings and the pixel buffers each format takes, and the checks' switch that breaks the HEVC encoder.
//   - HEVC (opaque pages): 10-bit 4:2:0, every frame whole (scrubbing as before, no optimized media made from it), constant quality 0.75.
//     SkyCut fills its 4:2:0 buffers itself (`WebMotionTenBit`): the system's way loses colour. 4:2:0 on purpose: the finished film is
//     4:2:0 as well, and at a clip's own size it comes out as good as from ProRes (docs/architecture/web-motion-renderer.md, section 8).
//   - ProRes 4444 (pages with transparency, or asked for): premultiplied BGRA, as WebKit draws.
// Both are tagged BT.709 like SkyCut's other made-up sources (`AlphaSourceCopies`).
// Does not own: writing (`FrameEncoder`), which format a page gets (`FramePasses`).

enum MovieSettings {
    static let hevcQuality = 0.75

    static func output(_ format: WebMotionMovieFormat, width: Int, height: Int) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: format == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.proRes4444,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: otherColourForChecks ? [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_SMPTE_C,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_601_4,
            ] : [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        guard format == .hevc else { return settings }
        settings[AVVideoCompressionPropertiesKey] = [
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            kVTCompressionPropertyKey_Quality as String: hevcQuality,
            kVTCompressionPropertyKey_MaxKeyFrameInterval as String: 1,
            kVTCompressionPropertyKey_AllowTemporalCompression as String: false,
            kVTCompressionPropertyKey_AllowFrameReordering as String: false,
        ] as [String: Any]
        return settings
    }

    static func pixelFormat(_ format: WebMotionMovieFormat) -> OSType {
        format == .hevc ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
    }

    /// Checks only (`SRTFLOW_WEB_MOTION_TEST_COLOUR=601`): movies tagged BT.601, as an encoder of another setting would write them:
    /// a part render's new frames then can't share the kept movie's format description and must be refused.
    static var otherColourForChecks: Bool { ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_COLOUR"] == "601" }

    /// Checks only (`SRTFLOW_WEB_MOTION_TEST_HEVC`): an HEVC encoder that isn't there, fails on its third frame, takes no frame any more, or
    /// never finishes.
    enum BrokenHEVC: String {
        case missing, fails, hangs, unfinished
        static let wanted = ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_HEVC"].flatMap(Self.init(rawValue:))
    }
}
