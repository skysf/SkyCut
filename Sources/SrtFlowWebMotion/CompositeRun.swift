import CoreMedia
import Darwin
import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - A composite: some frames drawn now, the others kept from a movie that is there; or a composite drawn again
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 7.3–7.8), in order: the kept movie is the one named (its identity, format,
// alpha and frames); each page that draws is loaded (three instances for the newest, one for each earlier one); next to each
// drawn run up to two kept frames a side are drawn with the new page and must hash as the kept movie's receipt says
// (`seams_differ`); each encode is drawn (its first frame fed first, marked when the movie has alpha, a lead-in when the
// movie no longer shows it) into the kept movie's format and alpha mode, a see-through frame into a movie without alpha
// refused; samples drawn again; the empty-frame rule over the whole movie; the moments of each part; the join by passthrough
// (`MovieJoin`) and its proofs: one format description, every kept sample's bytes, the frames on both sides of every join
// decoded exactly as in the movie each came from, the kept movie unchanged after it all. Anything else is refused, never
// encoded another way. Claims only what that shows (7.4): kept byte for byte, seams checked at N frames.
// Does not own: drawing one frame (`FrameDrawer`), loading a page (`HelperRun`), the recipe (SkyCut, `MotionRecipe`).

@MainActor
final class CompositeRun {
    typealias Loaded = (workers: [PageWorker], moments: [WebMotionMoment])
    typealias Loader = (_ source: Int, _ instances: Int) async throws -> Loaded

    private let request: WebMotionRequest
    private let composite: WebMotionComposite
    private let drawer: FrameDrawer
    private let load: Loader
    private let report = HelperReport.shared
    private let memory: FrameMemory
    private let scratch: FrameMemory
    private var format = WebMotionMovieFormat.prores4444
    private var hasAlpha = true
    private var hint: CMFormatDescription?
    private var hashes: [String?]
    private var blank: [Bool]
    /// Each frame's transparency evidence: drawn now, or as the kept movie's receipt says (nil: unknown).
    private var seeThrough: [Bool?]
    private var drawnBy: [Int: (source: Int, worker: Int)] = [:]
    /// Where each drawn frame's sample is: its encode and its place in that encode (after a lead-in, if any).
    private var encodeOf: [Int: (encode: Int, position: Int)] = [:]
    private var sources: [Int: Loaded] = [:]
    private var staging: URL?
    private var encodeMovies: [URL] = []
    private var fed: [[Int]] = []
    /// Frames drawn so far and in all (seams, encodes with their lead-ins, samples): a progress event after each batch.
    private var progressDone = 0
    private lazy var progressTotal: Int = composite.encodes.reduce(0) { total, plan in
        let frames = plan.frames.reduce(0) { $0 + $1.count }
        return total + frames + (plan.frames.contains { $0.contains(plan.firstFrame) } ? 0 : 1)
    } + 4 * composite.encodes.count + request.samples * (composite.earlier.count + 1)

    private func drewFrames(_ count: Int) {
        progressDone += count
        report.progress("frames", done: min(progressDone, progressTotal), total: progressTotal)
    }

    init(request: WebMotionRequest, composite: WebMotionComposite, drawer: FrameDrawer, load: @escaping Loader) {
        self.request = request
        self.composite = composite
        self.drawer = drawer
        self.load = load
        memory = FrameMemory(width: request.width, height: request.height)
        scratch = FrameMemory(width: request.width, height: request.height)
        hashes = Array(repeating: nil, count: request.frameCount)
        blank = Array(repeating: false, count: request.frameCount)
        seeThrough = Array(repeating: nil, count: request.frameCount)
    }

    private var frames: Int { request.frameCount }
    private var baseURL: URL? { composite.base.map { URL(fileURLWithPath: $0.path) } }

    func run() async throws {
        let start = report.elapsed
        try await checkBase()
        try await loadSources()
        let seams = try await drawSeams()
        try await drawEncodes()
        report.timing.renderSeconds = report.elapsed - start
        try await drawSamplesAgain()
        try await drawer.checkCapability(sources.values.flatMap(\.workers))
        report.pass(.noPageErrors, "No page errors.")
        try checkBlankFrames()
        try composeMoments()
        let joinStart = report.elapsed
        let (joined, pieces) = try await joinMovies()
        let proofs = try await prove(joined, pieces)
        report.timing.joinSeconds = report.elapsed - joinStart
        try await finish(joined)
        report.part = WebMotionPartReport(drawn: drawnRuns(), firstFrames: fed.map { $0[0] }, keptByteForByte: proofs.keptBytes,
                                          seamFramesDecoded: proofs.decoded, seamFramesDrawn: seams, base: composite.base?.sha256)
        report.pass(.noTimeout, "Slowest frame " + String(format: "%.2f", drawer.slowest) + " s.")
    }

    // MARK: The kept movie

    private func refuse(_ reason: WebMotionPartRefusal.Reason, _ message: String, frame: Int? = nil) -> WebMotionPartRefusal {
        WebMotionPartRefusal(reason: reason, message: message, time: frame.map(request.time(ofFrame:)))
    }

    private func checkBase() async throws {
        guard let base = composite.base, let url = baseURL else {
            format = composite.format ?? .prores4444
            hasAlpha = composite.hasAlpha ?? true
            guard !(format == .hevc && hasAlpha) else { throw HelperFailure(description: "An HEVC composite can't have alpha.") }
            return
        }
        let changed = "The kept movie is not the one its receipt names (it was replaced or changed)."
        guard WebMotionFileIdentity.of(url) == base.file, let description = try? await MovieJoin.formatDescription(of: url) else {
            throw refuse(.baseChanged, changed)
        }
        let codec = CMFormatDescriptionGetMediaSubType(description)
        guard codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_AppleProRes4444 else { throw refuse(.baseChanged, changed) }
        format = codec == kCMVideoCodecType_HEVC ? .hevc : .prores4444
        hasAlpha = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool == true
        guard composite.format.map({ $0 == format }) ?? true, composite.hasAlpha.map({ $0 == hasAlpha }) ?? true,
              (try? await MovieReadBack.verify(url, format: format, hasAlpha: hasAlpha, frames: frames, fps: request.fps)) != nil else {
            throw refuse(.baseChanged, changed)
        }
        hint = description
        let clear = base.seeThroughFrames.map(Set.init)
        for frame in 0..<frames where !isDrawn(frame) {
            hashes[frame] = base.frameHashes[frame]
            blank[frame] = base.blankFrames.contains(frame)
            seeThrough[frame] = clear.map { $0.contains(frame) }
        }
    }

    private lazy var drawnFrames: Set<Int> = Set(composite.encodes.flatMap { $0.frames.flatMap { Array($0) } })
    private func isDrawn(_ frame: Int) -> Bool { drawnFrames.contains(frame) }

    /// The kept frames as maximal runs, in order.
    private func keptRuns() -> [Range<Int>] {
        var kept: [Range<Int>] = []
        var cursor = 0
        for run in drawnRuns() {
            if run.lowerBound > cursor { kept.append(cursor..<run.lowerBound) }
            cursor = run.upperBound
        }
        if cursor < frames { kept.append(cursor..<frames) }
        return kept
    }

    /// The drawn frames as maximal runs, in order.
    private func drawnRuns() -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for frame in drawnFrames.sorted() {
            if let last = runs.last, last.upperBound == frame { runs[runs.count - 1] = last.lowerBound..<(frame + 1) }
            else { runs.append(frame..<(frame + 1)) }
        }
        return runs
    }

    private func source(drawing frame: Int) -> Int { composite.encodes.first { $0.frames.contains { $0.contains(frame) } }?.source ?? 0 }

    // MARK: Drawing

    private func loadSources() async throws {
        let used = Set(composite.encodes.map(\.source)).sorted()
        let started = report.elapsed
        for source in used {
            sources[source] = try await load(source, source == 0 ? min(request.workers, frames) : 1)
        }
        report.timing.loadSeconds = report.elapsed - started
        report.pass(.loads, "Loaded \(used.count) page\(used.count == 1 ? "" : "s") on "
            + "\(sources.values.reduce(0) { $0 + $1.workers.count }) page instances.")
        report.pass(.frameEntry, "window.motion.frame(t) is defined.")
    }

    /// Up to two kept frames a side of each drawn run, drawn with the page that draws the run: as the kept movie's receipt says.
    private func drawSeams() async throws -> Int {
        guard let base = composite.base else { return 0 }
        var seams: [(frame: Int, source: Int)] = []
        for run in drawnRuns() {
            for frame in MotionRecipe.seamFrames(around: run, frameCount: frames) where !isDrawn(frame) {
                seams.append((frame, source(drawing: frame < run.lowerBound ? run.lowerBound : run.upperBound - 1)))
            }
        }
        for seam in seams {
            let workers = sources[seam.source]!.workers
            let captured = try await drawer.draw(workers[seam.frame % workers.count], t: request.time(ofFrame: seam.frame))
            let pixels = try FrameCapture.write(captured, into: memory.base, bytesPerRow: memory.bytesPerRow, scratch: scratch)
            drewFrames(1)
            guard WebMotionPixels.digest(pixels) == base.frameHashes[seam.frame] else {
                throw refuse(.seamsDiffer, "The kept frame at t = " + String(format: "%.3f", request.time(ofFrame: seam.frame))
                    + " s (frame \(seam.frame)) draws differently with the new page, so its part wouldn't meet the kept frames. "
                    + "Change only frames inside the range, or render the whole shot.", frame: seam.frame)
            }
        }
        return seams.count
    }

    private func drawEncodes() async throws {
        for (index, plan) in composite.encodes.enumerated() {
            let frames = plan.frames.flatMap { Array($0) }.sorted()
            let order = (frames.contains(plan.firstFrame) ? [] : [plan.firstFrame]) + frames
            let url = try stagingFolder().appendingPathComponent("encode-\(index).mov")
            let encoder = try FrameEncoder(url: url, format: format, hasAlpha: hasAlpha, width: request.width, height: request.height,
                                           fps: request.fps)
            do {
                try await draw(order, source: plan.source, leadIn: order.count > frames.count, encode: index, into: encoder)
                try await encoder.finish(frames: order.count)
                try await MovieReadBack.verify(url, format: format, hasAlpha: hasAlpha, frames: order.count, fps: request.fps)
            } catch {
                encoder.abandon()
                throw error
            }
            encodeMovies.append(url)
            fed.append(order)
        }
    }

    private func draw(_ order: [Int], source: Int, leadIn: Bool, encode: Int, into encoder: FrameEncoder) async throws {
        let workers = sources[source]!.workers
        var position = 0
        while position < order.count {
            let batch = Array(order[position..<min(order.count, position + workers.count)])
            let jobs = batch.enumerated().map { (workers[($0.offset + position) % workers.count], request.time(ofFrame: $0.element)) }
            let captured = await drawer.batch(jobs)
            for (offset, result) in captured.enumerated() {
                let frame = batch[offset], at = position + offset
                let pixels = try FrameCapture.write(try result.get(), into: memory.base, bytesPerRow: memory.bytesPerRow, scratch: scratch)
                let alpha = WebMotionPixels.alphaRange(pixels)
                guard hasAlpha || alpha.min >= WebMotionPixels.opaqueAlpha else {
                    throw refuse(.seeThrough, "The frame at t = " + String(format: "%.3f", request.time(ofFrame: frame))
                        + " s is see-through, and the kept movie has no alpha: render the whole shot.", frame: frame)
                }
                if !(leadIn && at == 0) {
                    hashes[frame] = WebMotionPixels.digest(pixels)
                    blank[frame] = alpha.max == 0
                    seeThrough[frame] = alpha.min < WebMotionPixels.opaqueAlpha
                    drawnBy[frame] = (source, at % workers.count)
                    encodeOf[frame] = (encode, at)
                }
                try await encoder.append(pixels, index: at)
            }
            position += batch.count
            drewFrames(batch.count)
        }
    }

    /// Spread over each page's drawn frames, drawn again on the next page instance, last first.
    private func drawSamplesAgain() async throws {
        var count = 0
        for source in sources.keys.sorted() {
            let frames = drawnBy.filter { $0.value.source == source }.keys.sorted()
            let workers = sources[source]!.workers
            for pick in FramePasses.samples(frames: frames.count, count: request.samples).reversed() {
                let frame = frames[pick], second = (drawnBy[frame]!.worker + 1) % workers.count
                let captured = try await drawer.draw(workers[second], t: request.time(ofFrame: frame))
                let pixels = try FrameCapture.write(captured, into: memory.base, bytesPerRow: memory.bytesPerRow, scratch: scratch)
                drewFrames(1)
                guard WebMotionPixels.digest(pixels) == hashes[frame] else {
                    throw drawer.changed(frame, how: workers.count == 1 ? "on the same page instance" : "on another page instance")
                }
                count += 1
            }
        }
        report.pass(.sameTwice, "\(count) drawn frame\(count == 1 ? "" : "s") drawn a second time (last first) came out identical.")
    }

    private func checkBlankFrames() throws {
        let verdict = WebMotionBlankFrames.verdict(blank: blank)
        report.blankFrames = verdict.blank
        guard verdict.passed else {
            throw PageFailure(check: .noBlankFrames, message: verdict.detail, time: verdict.failingFrame.map(request.time(ofFrame:)))
        }
        report.pass(.noBlankFrames, verdict.detail)
    }

    /// Each part's source moments inside that part; the kept frames' moments as the kept movie had them (7.8).
    private func composeMoments() throws {
        func shared(_ moments: [WebMotionMoment]) -> [MotionMoment] { moments.map { MotionMoment(name: $0.name, frame: $0.frame, time: $0.time) } }
        var parts = composite.encodes.flatMap { plan in plan.frames.map { MotionMoments.PartMoments(frames: $0, moments: shared(sources[plan.source]!.moments)) } }
        if let base = composite.base {
            parts += keptRuns().map { MotionMoments.PartMoments(frames: $0, moments: shared(base.moments)) }
        }
        switch MotionMoments.composite(parts) {
        case .twice(let why): throw refuse(.momentTwice, why)
        case .moments(let moments):
            report.moments = moments.map { WebMotionMoment(name: $0.name, frame: $0.frame, time: $0.time) }
            for still in MotionMoments.unchanged(moments, frameHashes: hashes.map { $0 ?? "" }) {
                report.momentWarnings.append("The picture doesn't change at '\(still.name)' (t = " + String(format: "%.3f", still.time) + " s).")
            }
        }
    }

    // MARK: The join and its proofs

    /// The movie and sample a frame of the joined movie is copied from: its encode's, or the kept movie's at the same index.
    private func origin(of frame: Int) -> (movie: URL, sample: Int) {
        guard let drawn = encodeOf[frame] else { return (baseURL!, frame) }
        return (encodeMovies[drawn.encode], drawn.position)
    }

    private func joinMovies() async throws -> (URL, [MovieJoin.Piece]) {
        var pieces: [MovieJoin.Piece] = []
        for frame in 0..<frames {
            let from = origin(of: frame)
            if let last = pieces.last, last.movie == from.movie, last.frames.upperBound == frame,
               last.firstSample + last.frames.count == from.sample {
                pieces[pieces.count - 1] = MovieJoin.Piece(movie: last.movie, frames: last.frames.lowerBound..<(frame + 1), firstSample: last.firstSample)
            } else {
                pieces.append(MovieJoin.Piece(movie: from.movie, frames: frame..<(frame + 1), firstSample: from.sample))
            }
        }
        let first = try await MovieJoin.formatDescription(of: encodeMovies[0])
        let hint = self.hint ?? first
        for movie in encodeMovies {
            guard CMFormatDescriptionEqual(try await MovieJoin.formatDescription(of: movie), otherFormatDescription: hint) else {
                throw refuse(.formatDiffers, "The new frames' format description differs from the kept movie's, so one movie can't hold "
                    + "both. Render the whole shot.")
            }
        }
        let joined = try stagingFolder().appendingPathComponent("joined.mov")
        let pulse = ProgressPulse()
        do {
            try await pulse.reporting("join", total: frames) {
                try await MovieJoin.join(pieces, hint: hint, frames: frames, fps: request.fps, to: joined, pulse: pulse)
            }
        } catch {
            throw refuse(.joinFailed, "The parts could not be joined: \(error)")
        }
        return (joined, pieces)
    }

    private func prove(_ joined: URL, _ pieces: [MovieJoin.Piece]) async throws -> (keptBytes: Bool?, decoded: Int) {
        do {
            try await MovieReadBack.verify(joined, format: format, hasAlpha: hasAlpha, frames: frames, fps: request.fps)
        } catch {
            throw refuse(.joinFailed, "The joined movie doesn't read back as one movie: \(error)")
        }
        // What each frame must be, from what was drawn and kept, never from the join's own plan: a kept frame is the kept movie's
        // sample at the same index, a drawn one its encode's sample at the place it was fed.
        var keptBytes: Bool?
        let pulse = ProgressPulse()
        if let baseURL {
            for run in keptRuns() {
                let equal = try await pulse.reporting("prove", total: frames) {
                    try await MovieJoin.samplesEqual(MovieJoin.Piece(movie: baseURL, frames: run, firstSample: run.lowerBound), in: joined,
                                                     fps: request.fps, pulse: pulse)
                }
                guard equal else {
                    throw refuse(.joinFailed, "A kept frame's sample changed in the join (frames \(run)).", frame: run.lowerBound)
                }
                keptBytes = true
            }
        }
        var seamFrames = Set<Int>()
        for piece in pieces.dropFirst() { seamFrames.formUnion((piece.frames.lowerBound - 2)..<(piece.frames.lowerBound + 2)) }
        let checked = seamFrames.filter { (0..<frames).contains($0) }.sorted()
        for frame in checked {
            let expected = encodeOf[frame].map { (movie: encodeMovies[$0.encode], sample: $0.position) } ?? (movie: baseURL!, sample: frame)
            report.progress("prove", done: frame, total: frames)
            guard try await MovieJoin.decodesEqual(joined, frame: frame, expected.movie, sample: expected.sample, fps: request.fps) else {
                throw refuse(.joinFailed, "The frame at t = " + String(format: "%.3f", request.time(ofFrame: frame))
                    + " s decodes differently after the join.", frame: frame)
            }
        }
        if let base = composite.base, WebMotionFileIdentity.of(URL(fileURLWithPath: base.path)) != base.file {
            throw refuse(.baseChanged, "The kept movie changed while the parts were joined.")
        }
        return (keptBytes, checked.count)
    }

    private func finish(_ joined: URL) async throws {
        let start = report.elapsed
        report.movieDigest = try await MovieHashing.digest(of: joined)
        report.timing.hashSeconds = report.elapsed - start
        report.frameCount = frames
        report.frameHashes = hashes.map { $0 ?? "" }
        // The frames' own evidence, never the channel's presence (Codex CXSHOTS3 B8: a range that made the only see-through frames
        // opaque was still called transparent). Kept frames without a record leave it unmeasured: nil, and "has alpha".
        if seeThrough.allSatisfy({ $0 != nil }) {
            let clear = seeThrough.indices.filter { seeThrough[$0] == true }
            report.seeThroughFrames = clear
            report.transparent = !clear.isEmpty
            report.movie = WebMotionMovieReport(format: format, clearAt: clear.first.map(request.time(ofFrame:)))
        } else {
            report.seeThroughFrames = nil
            report.transparent = hasAlpha
            report.movie = WebMotionMovieReport(format: format)
        }
        guard rename(joined.path, request.outputPath) == 0 else {
            throw HelperFailure(description: "The joined movie could not be moved into place: \(String(cString: strerror(errno))).")
        }
    }

    /// A folder of this render's own beside the output, gone when the helper ends (as `FramePasses` does).
    private func stagingFolder() throws -> URL {
        if let staging { return staging }
        let parent = URL(fileURLWithPath: request.outputPath).deletingLastPathComponent()
        var template = Array(parent.appendingPathComponent(".skycut-web-motion-XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else {
            throw HelperFailure(description: "No folder could be made beside \(request.outputPath): \(String(cString: strerror(errno))).")
        }
        let folder = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        report.onExit { try? FileManager.default.removeItem(at: folder) }
        staging = folder
        return folder
    }
}
