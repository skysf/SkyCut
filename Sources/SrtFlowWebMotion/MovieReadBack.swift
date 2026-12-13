import AVFoundation
import Foundation
import SrtFlowWebMotionKit

// MARK: - Reading a written movie back before it is accepted
//
// Owns: is the file what SkyCut will take it for — one video track in the format that was meant from its first frame to its last (one format
// description: SkyCut reads the first), its alpha and the `almo` premultiplied tag, or none, one sample per frame, each a whole frame at
// its own time, and exactly frames / fps long. Reads the sample tables only, no picture is decoded.
// Does not own: writing it (`FrameEncoder`), what to do when it is wrong (`FramePasses`).

enum MovieReadBack {
    static func verify(_ url: URL, format: WebMotionMovieFormat, hasAlpha: Bool, frames: Int, fps: Int) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw FrameEncoder.Failure(description: "The written movie has no video track.")
        }
        let descriptions = try await track.load(.formatDescriptions)
        guard let description = descriptions.first, descriptions.count == 1 else {
            throw FrameEncoder.Failure(description: "The written movie changes its format on the way (\(descriptions.count) descriptions).")
        }
        try checkCodecAndAlpha(description, format: format, hasAlpha: hasAlpha)
        let duration = try await track.load(.timeRange).duration
        let expected = CMTime(value: Int64(frames), timescale: Int32(fps))
        guard CMTimeCompare(duration, expected) == 0 else {
            throw FrameEncoder.Failure(description: "The written movie is \(duration.seconds) s long, expected \(expected.seconds) s.")
        }
        guard try await track.load(.canProvideSampleCursors) else {
            throw FrameEncoder.Failure(description: "The written movie's frames could not be read back.")
        }
        try checkSamples(of: track, frames: frames, fps: fps)
    }

    private static func checkCodecAndAlpha(_ description: CMFormatDescription, format: WebMotionMovieFormat, hasAlpha: Bool) throws {
        let codec = CMFormatDescriptionGetMediaSubType(description)
        let wanted = format == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_AppleProRes4444
        let alpha = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool
        guard codec == wanted, (alpha == true) == hasAlpha else {
            throw FrameEncoder.Failure(description: "The written movie is not \(format.rawValue) \(hasAlpha ? "with" : "without") alpha (codec "
                + "\(codec), alpha \(String(describing: alpha))).")
        }
        guard hasAlpha else { return }
        let atoms = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        let mode = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_AlphaChannelMode) as? String
        guard atoms?["almo"] != nil, mode == (kCMFormatDescriptionAlphaChannelMode_PremultipliedAlpha as String) else {
            throw FrameEncoder.Failure(description: "The written movie is not tagged as premultiplied alpha (almo \(atoms?["almo"] != nil), "
                + "mode \(mode ?? "none")).")
        }
    }

    private static func checkSamples(of track: AVAssetTrack, frames: Int, fps: Int) throws {
        guard let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else {
            throw FrameEncoder.Failure(description: "The written movie has no frame.")
        }
        var count = 0
        repeat {
            guard cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue,
                  CMTimeCompare(cursor.presentationTimeStamp, CMTime(value: Int64(count), timescale: Int32(fps))) == 0 else {
                throw FrameEncoder.Failure(description: "Frame \(count) of the written movie is at \(cursor.presentationTimeStamp.seconds) s "
                    + "or not a whole frame.")
            }
            count += 1
        } while count <= frames && cursor.stepInDecodeOrder(byCount: 1) == 1
        guard count == frames else {
            throw FrameEncoder.Failure(description: "The written movie has \(count) frames, expected \(frames).")
        }
    }
}
