import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import SrtFlowWebMotionKit

// MARK: - Joining encodes into one movie by passthrough, and proving the join
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 7.3 and 7.4): the format description a movie's samples carry, copying
// compressed samples from several movies into one (never decoded, never encoded again), each retimed to its frame's time,
// and the evidence a claim needs: every copied sample's bytes equal to its origin's, the frames on both sides of each join
// decoding exactly as in the movie each came from. All of it off the main thread (blocking AVAssetReader calls), one call at
// a time. Does not own: which frame comes from where (`CompositeRun`), reading a movie back (`MovieReadBack`).

enum MovieJoin {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Output frames `frames` come from `movie`'s samples `firstSample…`, in order.
    struct Piece: Equatable {
        let movie: URL
        let frames: Range<Int>
        let firstSample: Int
    }

    private static let queue = DispatchQueue(label: "SrtFlow.webMotion.join", qos: .userInitiated)

    /// Runs blocking AVFoundation work on the join's own queue.
    private static func off<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// The single format description of the movie's first video track.
    static func formatDescription(of url: URL) async throws -> CMFormatDescription {
        let descriptions = try await movie(url).track.load(.formatDescriptions)
        guard descriptions.count == 1, let description = descriptions.first else {
            throw Failure(description: "\(url.lastPathComponent) has \(descriptions.count) format descriptions.")
        }
        return description
    }

    /// A movie's first video track, with its asset kept alive (a track holds its asset weakly).
    private struct Movie: @unchecked Sendable {
        let asset: AVURLAsset
        let track: AVAssetTrack
    }

    private static func movie(_ url: URL) async throws -> Movie {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure(description: "\(url.lastPathComponent) has no video track.")
        }
        return Movie(asset: asset, track: track)
    }

    /// Copies every piece's samples, in order, into one movie at `output`, each at its frame's time.
    static func join(_ pieces: [Piece], hint: CMFormatDescription, frames: Int, fps: Int, to output: URL, pulse: ProgressPulse) async throws {
        var movies: [URL: Movie] = [:]
        for piece in pieces where movies[piece.movie] == nil { movies[piece.movie] = try await movie(piece.movie) }
        let sources = movies
        nonisolated(unsafe) let format = hint
        try await off {
            let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
            input.expectsMediaDataInRealTime = false
            let scale = FrameEncoder.timescale(fps: fps)
            input.mediaTimeScale = scale
            writer.movieTimeScale = scale
            guard writer.canAdd(input) else { throw Failure(description: "The joined movie refused its video track.") }
            writer.add(input)
            guard writer.startWriting() else { throw Failure(description: "The joined movie could not be started: \(String(describing: writer.error)).") }
            writer.startSession(atSourceTime: .zero)
            for piece in pieces {
                let samples = try SampleReader(sources[piece.movie]!, from: piece.firstSample, count: piece.frames.count, fps: fps)
                for offset in 0..<piece.frames.count {
                    let retimed = try retime(try samples.next(), to: piece.frames.lowerBound + offset, fps: fps)
                    while !input.isReadyForMoreMediaData {
                        guard writer.status == .writing else { break }
                        usleep(2_000)
                    }
                    guard writer.status == .writing, input.append(retimed) else {
                        throw Failure(description: "Frame \(piece.frames.lowerBound + offset) could not be joined: \(String(describing: writer.error)).")
                    }
                    pulse.advance()
                }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: Int32(fps)))
            let done = DispatchSemaphore(value: 0)
            writer.finishWriting { done.signal() }
            done.wait()
            guard writer.status == .completed else {
                throw Failure(description: "The joined movie could not be finished: \(String(describing: writer.error)).")
            }
        }
    }

    /// The compressed samples `first..<first + count` of a movie, one at a time (a passthrough buffer may hold several), each
    /// checked to be at its frame's time.
    private final class SampleReader {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private let first: Int
        private let fps: Int
        private var buffer: CMSampleBuffer?
        private var inBuffer = 0
        private(set) var taken = 0

        init(_ movie: Movie, from first: Int, count: Int, fps: Int) throws {
            reader = try AVAssetReader(asset: movie.asset)
            output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.timeRange = CMTimeRange(start: CMTime(value: Int64(first), timescale: Int32(fps)),
                                           duration: CMTime(value: Int64(count), timescale: Int32(fps)))
            reader.add(output)
            (self.first, self.fps) = (first, fps)
            guard reader.startReading() else { throw Failure(description: "A movie could not be read: \(String(describing: reader.error)).") }
        }

        deinit { reader.cancelReading() }

        func next() throws -> CMSampleBuffer {
            while buffer == nil || inBuffer >= CMSampleBufferGetNumSamples(buffer!) {
                guard let next = output.copyNextSampleBuffer() else {
                    throw Failure(description: "A movie ran out of samples at \(first + taken).")
                }
                (buffer, inBuffer) = (next, 0)
            }
            var single: CMSampleBuffer?
            guard CMSampleBufferCopySampleBufferForRange(allocator: nil, sampleBuffer: buffer!, sampleRange: CFRange(location: inBuffer, length: 1),
                                                         sampleBufferOut: &single) == noErr, let single,
                  CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(single), CMTime(value: Int64(first + taken), timescale: Int32(fps))) == 0 else {
                throw Failure(description: "Sample \(first + taken) of a movie is out of place.")
            }
            inBuffer += 1
            taken += 1
            return single
        }
    }

    private static func retime(_ sample: CMSampleBuffer, to frame: Int, fps: Int) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(fps)),
                                        presentationTimeStamp: CMTime(value: Int64(frame), timescale: Int32(fps)),
                                        decodeTimeStamp: .invalid)
        var retimed: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                                    sampleTimingArray: &timing, sampleBufferOut: &retimed) == noErr, let retimed else {
            throw Failure(description: "Frame \(frame) could not be retimed.")
        }
        return retimed
    }

    /// Whether each sample of `piece` in `joined` (at its output frames) has exactly the bytes of its origin sample.
    static func samplesEqual(_ piece: Piece, in joined: URL, fps: Int, pulse: ProgressPulse) async throws -> Bool {
        let tracks = (try await movie(piece.movie), try await movie(joined))
        return try await off {
            // In lockstep, one sample of each at a time: nothing of a long run is held at once.
            let origin = try SampleReader(tracks.0, from: piece.firstSample, count: piece.frames.count, fps: fps)
            let copy = try SampleReader(tracks.1, from: piece.frames.lowerBound, count: piece.frames.count, fps: fps)
            for _ in 0..<piece.frames.count {
                guard try bytes(of: try origin.next()) == bytes(of: try copy.next()) else { return false }
                pulse.advance()
            }
            return true
        }
    }

    private static func bytes(of sample: CMSampleBuffer) throws -> Data {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { throw Failure(description: "A sample has no data.") }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        guard status == noErr else { throw Failure(description: "A sample's data could not be read.") }
        return data
    }

    /// Frame `frame` of `joined` and sample `sample` of `origin`, both decoded to BGRA: equal in every byte.
    static func decodesEqual(_ joined: URL, frame: Int, _ origin: URL, sample: Int, fps: Int) async throws -> Bool {
        let tracks = (try await movie(joined), try await movie(origin))
        return try await off { try decoded(tracks.0, frame, fps) == decoded(tracks.1, sample, fps) }
    }

    private static func decoded(_ movie: Movie, _ index: Int, _ fps: Int) throws -> Data {
        let reader = try AVAssetReader(asset: movie.asset)
        let output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.timeRange = CMTimeRange(start: CMTime(value: Int64(index), timescale: Int32(fps)), duration: CMTime(value: 1, timescale: Int32(fps)))
        reader.add(output)
        guard reader.startReading() else { throw Failure(description: "A movie could not be decoded: \(String(describing: reader.error)).") }
        defer { reader.cancelReading() }
        guard let sample = output.copyNextSampleBuffer(), let image = CMSampleBufferGetImageBuffer(sample) else {
            throw Failure(description: "Frame \(index) could not be decoded.")
        }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { throw Failure(description: "A decoded frame has no pixels.") }
        let row = CVPixelBufferGetWidth(image) * 4, stride = CVPixelBufferGetBytesPerRow(image)
        var data = Data(capacity: row * CVPixelBufferGetHeight(image))
        for y in 0..<CVPixelBufferGetHeight(image) { data.append(base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self), count: row) }
        return data
    }
}
