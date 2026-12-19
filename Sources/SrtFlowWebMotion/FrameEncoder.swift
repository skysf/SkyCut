import AVFoundation
import CoreVideo
import Foundation
import SrtFlowWebMotionKit

// MARK: - Writing the frames into one movie, in one of the two formats (`MovieSettings`)
//
// Owns: the writer. Frames come as premultiplied BGRA (what WebKit's snapshot gives).
//   - ProRes 4444 with alpha stores them as they are, and every buffer carries `AlphaChannelMode = premultiplied`: AVFoundation then writes
//     the `almo` box SkyCut reads (`SourceAlpha` in MediaProbe.swift; docs/architecture/freeze-frame.md 4a3 — premultiplied is what the
//     preview's compositor wants, and the export un-premultiplies by the tag).
//   - ProRes 4444 without alpha and HEVC (which stores the colour in 10 bits, `WebMotionTenBit`) take only opaque frames (`FramePasses`).
// Whether a movie has an alpha channel is settled with its first frame and can't change (`StoredAlpha.marked`).
// An HEVC encoder that takes no frame or doesn't finish within a time of its own is a failure the caller can answer (with ProRes 4444), not
// the end of the process like the page's time limits.
// Does not own: drawing frames (`PageWorker`, `FrameCapture`), choosing the format (`FramePasses`), reading the file back (`MovieReadBack`).

@MainActor
final class FrameEncoder {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    let format: WebMotionMovieFormat
    /// The movie carries alpha: see-through frames may come.
    let hasAlpha: Bool
    let url: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let fps: Int32
    /// How long this encoder may take no frame, and how long finishing may take; nil = only the render's total limit.
    private let patience: Double?
    private var tenBit: WebMotionTenBit?

    init(url: URL, format: WebMotionMovieFormat, hasAlpha: Bool, width: Int, height: Int, fps: Int) throws {
        self.url = url
        self.format = format
        self.hasAlpha = hasAlpha
        self.fps = Int32(fps)
        tenBit = format == .hevc ? WebMotionTenBit(width: width, height: height) : nil
        patience = format == .hevc ? (MovieSettings.BrokenHEVC.wanted == nil ? 20 : 1) : nil
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings = MovieSettings.output(format, width: width, height: height)
        let missing = format == .hevc && MovieSettings.BrokenHEVC.wanted == .missing
        guard !missing, writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw Failure(description: "This Mac cannot write \(format == .hevc ? "HEVC" : "ProRes 4444") at \(width)×\(height).")
        }
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let scale = FrameEncoder.timescale(fps: fps)
        input.mediaTimeScale = scale
        writer.movieTimeScale = scale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: MovieSettings.pixelFormat(format),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw Failure(description: "The movie writer refused the video track.") }
        writer.add(input)
        guard writer.startWriting() else {
            throw Failure(description: "The movie could not be started: \(writer.error?.localizedDescription ?? "unknown error").")
        }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ frame: WebMotionFrameBytes, index: Int) async throws {
        let buffer = try makeBuffer()
        CVPixelBufferLockBaseAddress(buffer, [])
        let filled = format == .hevc ? fillTenBit(buffer, with: frame)
            : fillBGRA(buffer, with: frame, alpha: hasAlpha ? (index == 0 ? .marked : .kept) : .full)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard filled else { throw Failure(description: "A frame buffer has no memory.") }
        try await waitUntilReady()
        if format == .hevc, MovieSettings.BrokenHEVC.wanted == .fails, index == 2 {
            throw Failure(description: "Frame 2 could not be written: broken by the checks.")
        }
        guard writer.status == .writing,
              adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
            throw Failure(description: "Frame \(index) could not be written: \(writer.error?.localizedDescription ?? "unknown error").")
        }
    }

    /// The last frame lasts one frame: the track is exactly frames / fps long.
    func finish(frames: Int) async throws {
        guard writer.status == .writing else { throw unfinished() }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: fps))
        guard await finishWriting() else {
            throw Failure(description: "The encoder did not finish the movie within \(Int(patience ?? 0)) s.")
        }
        guard writer.status == .completed else { throw unfinished() }
    }

    /// Gives the movie up. `cancelWriting` may block while an encoder is stuck and deletes the file when it gets through: it runs on its own,
    /// and nothing else is ever written at this encoder's path afterwards (`FramePasses.begin`).
    func abandon() {
        nonisolated(unsafe) let writer = writer
        DispatchQueue.global(qos: .utility).async { writer.cancelWriting() }
    }

    nonisolated private static func commonDivisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : commonDivisor(b, a % b) }

    /// Every frame at its exact time, whatever the frame rate: 600 a second, AVFoundation's own, has no place for 1/29 s. A
    /// joined movie (`MovieJoin`) uses the same clock.
    nonisolated static func timescale(fps: Int) -> CMTimeScale { CMTimeScale(600 / commonDivisor(600, fps) * fps) }

    private func unfinished() -> Failure {
        Failure(description: "The movie could not be finished: \(writer.error?.localizedDescription ?? "unknown error").")
    }

    // MARK: Buffers

    private func makeBuffer() throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess,
              let buffer = made else { throw Failure(description: "No pixel buffer for the next frame.") }
        if format == .hevc {
            for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                                 (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                                 (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
                                 (kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Left)] {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
        } else {
            CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha,
                                  .shouldPropagate)
        }
        return buffer
    }

    private func fillTenBit(_ buffer: CVPixelBuffer, with frame: WebMotionFrameBytes) -> Bool {
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
            return false
        }
        tenBit?.write(frame, luma: luma, lumaBytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0),
                      chroma: chroma, chromaBytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
        return true
    }

    private func fillBGRA(_ buffer: CVPixelBuffer, with frame: WebMotionFrameBytes, alpha: WebMotionPixels.StoredAlpha) -> Bool {
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        WebMotionPixels.copy(frame, to: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), alpha: alpha)
        return true
    }

    // MARK: Waiting for the encoder

    private func waitUntilReady() async throws {
        let started = ProcessInfo.processInfo.systemUptime
        while !input.isReadyForMoreMediaData || (format == .hevc && MovieSettings.BrokenHEVC.wanted == .hangs) {
            guard writer.status == .writing else { return }
            if let patience, ProcessInfo.processInfo.systemUptime - started > patience {
                throw Failure(description: "The encoder took no frame for \(Int(patience)) s.")
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    /// false: not done within `patience`. Whichever comes first answers.
    private func finishWriting() async -> Bool {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            if format != .hevc || MovieSettings.BrokenHEVC.wanted != .unfinished { writer.finishWriting { answer.give(true) } }
            guard let patience else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + patience) { answer.give(false) }
        }
    }
}

/// One answer to a continuation from whichever of two callbacks comes first.
private final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func give(_ value: Bool) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}
