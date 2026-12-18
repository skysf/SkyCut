import Darwin
import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - Drawing every frame, then the checks that need the frames (MCP-75)
//
// Owns: the main pass (frame i drawn by page instance i mod k, k frames in flight, written in order) and which movie it becomes, the
// per-frame limits and page errors, "no empty frame", "same t twice" (sample frames drawn again in reverse order on the next page
// instance, compared by SHA-256 of their pixels).
// Which movie (docs/architecture/web-motion-renderer.md, section 8): HEVC as long as every frame is opaque, ProRes 4444 otherwise. Frames are
// written as they are drawn, so a page that turns see-through later starts over from frame 0 in ProRes 4444 with alpha, and one whose HEVC
// encoder fails in ProRes 4444 — always from the page, never from the movie given up. Frames drawn again must come out as they did.
// Does not own: loading and calibration (`HelperRun`), what a page is allowed to do (`Lockdown`, `PageClock`), writing (`FrameEncoder`),
// reading the movie back (`MovieReadBack`).

@MainActor
final class FramePasses {
    /// This movie can't be the one; what was learned (`clearAt`, `hevcProblem`) picks the next. At most twice: each is learned once.
    private struct StartOver: Error {}

    private let request: WebMotionRequest
    private let workers: [PageWorker]
    private let path: WebMotionAlphaPath
    private let report = HelperReport.shared
    private let memory: FrameMemory
    private let scratch: FrameMemory
    private var hashes: [String] = []
    private var blank: [Bool] = []
    /// The time of the first frame with a pixel below the opaque alpha (the movie must carry alpha).
    private var clearAt: Double?
    private var hevcProblem: String?
    /// Where movies are begun (`stagingFolder`), and how many have been.
    private var staging: URL?
    private var begun = 0
    private var drawn = 0
    private var slowest = 0.0

    init(request: WebMotionRequest, workers: [PageWorker], path: WebMotionAlphaPath) {
        self.request = request
        self.workers = workers
        self.path = path
        memory = FrameMemory(width: request.width, height: request.height)
        scratch = FrameMemory(width: request.width, height: request.height)
    }

    func run() async throws {
        report.frameCount = request.frameCount
        let start = report.elapsed
        var written: WebMotionMovieFormat?
        while written == nil {
            do { written = try await writeMovie() } catch is StartOver {
                report.progress("frames", done: 0, total: request.frameCount)
            }
        }
        report.frameHashes = hashes
        warnAboutStillMoments()
        report.timing.renderSeconds = report.elapsed - start - report.timing.finishSeconds - (report.timing.hashSeconds ?? 0)
        report.timing.framesPerSecond = Double(drawn) / max(report.timing.renderSeconds, 0.001)
        report.timing.slowestFrameSeconds = slowest
        report.transparent = clearAt != nil
        report.movie = WebMotionMovieReport(format: written ?? .prores4444, clearAt: clearAt, hevcProblem: clearAt == nil ? hevcProblem : nil)
        try await checkCapability()
        report.pass(.noPageErrors, "No page errors.")
        try checkBlankFrames()
        try await drawSamplesAgain()
        try await checkCapability()
        report.pass(.noTimeout, "Slowest frame " + String(format: "%.2f", slowest) + " s (limits: script "
            + "\(Deadline.format(request.limits.script)) s, snapshot \(Deadline.format(request.limits.snapshot)) s, total "
            + "\(Deadline.format(request.limits.total)) s).")
    }

    // MARK: The movie

    /// Draws every frame into one movie and reads it back; the movie is at `request.outputPath` afterwards.
    private func writeMovie() async throws -> WebMotionMovieFormat {
        var encoder: FrameEncoder?
        do {
            try await drawEveryFrame { frame, opaque, index in
                let current = try encoder ?? self.makeEncoder()
                encoder = current
                guard current.hasAlpha || opaque else { throw StartOver() }
                try await current.append(frame, index: index)
            }
            guard let encoder else { throw HelperFailure(description: "No frame was drawn.") }
            let finishing = report.elapsed
            try await encoder.finish(frames: request.frameCount)
            try await readBack(encoder)
            try hash(encoder)
            try install(encoder)
            report.timing.finishSeconds = report.elapsed - finishing - (report.timing.hashSeconds ?? 0)
            return encoder.format
        } catch let failure as FrameEncoder.Failure where encoder?.format == .hevc {
            encoder?.abandon()
            hevcProblem = failure.description
            throw StartOver()
        } catch {
            encoder?.abandon()
            throw error
        }
    }

    /// Made at the first frame, from what is known by then: a see-through frame (this one, or one of the pass before) needs alpha; HEVC is for
    /// the others, unless it was refused or has failed.
    private func makeEncoder() throws -> FrameEncoder {
        if clearAt == nil, request.format.allowsHEVC, hevcProblem == nil {
            do { return try begin(.hevc) } catch { hevcProblem = "\(error)" }
        }
        return try begin(.prores4444)
    }

    /// Each movie at a name of its own: a writer given up deletes its file whenever it gets through.
    private func begin(_ format: WebMotionMovieFormat) throws -> FrameEncoder {
        let folder = try stagingFolder()
        begun += 1
        return try FrameEncoder(url: folder.appendingPathComponent("\(begun).mov"), format: format, hasAlpha: clearAt != nil,
                                width: request.width, height: request.height, fps: request.fps)
    }

    /// A folder of this render's own beside the output (the same volume: the finished movie is renamed out of it). Nothing is written or
    /// deleted outside it, whoever starts the helper and whatever lies beside the output; it goes when the helper ends, and with SkyCut's own
    /// folder around it when the helper is killed.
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

    /// A file that can't even be opened again is the encoder's failure like any other.
    private func readBack(_ encoder: FrameEncoder) async throws {
        do {
            try await MovieReadBack.verify(encoder.url, format: encoder.format, hasAlpha: encoder.hasAlpha, frames: request.frameCount,
                                           fps: request.fps)
        } catch let failure as FrameEncoder.Failure {
            throw failure
        } catch {
            throw FrameEncoder.Failure(description: "The written movie could not be read back: \(error.localizedDescription)")
        }
    }

    /// The whole file, once, after it read back right: what SkyCut's receipt binds (code-shots plan 7.6). rename(2) keeps the bytes.
    private func hash(_ encoder: FrameEncoder) throws {
        let start = report.elapsed
        do {
            report.movieDigest = try WebMotionMovieDigest.sha256(of: encoder.url)
        } catch {
            throw HelperFailure(description: "The written movie could not be read to hash it: \(error.localizedDescription)")
        }
        report.timing.hashSeconds = report.elapsed - start
    }

    private func install(_ encoder: FrameEncoder) throws {
        guard rename(encoder.url.path, request.outputPath) != 0 else { return }
        throw FrameEncoder.Failure(description: "The movie could not be moved into place: \(String(cString: strerror(errno))).")
    }

    /// Every frame, in order, to `write`: its pixels (valid during the call), whether it counts as opaque, its index.
    private func drawEveryFrame(_ write: (WebMotionFrameBytes, Bool, Int) async throws -> Void) async throws {
        let frames = request.frameCount
        var first = 0
        while first < frames {
            let captured = try await drawBatch(from: first, count: min(workers.count, frames - first))
            for (offset, result) in captured.enumerated() {
                // Frames of a batch are drawn at once; when several fail, the earliest is the one to report.
                let (pixels, opaque) = try take(result, index: first + offset)
                do {
                    try await write(pixels, opaque, first + offset)
                } catch {
                    // This movie is given up. The rest of the batch is drawn already: its errors and its pixels count all the same.
                    for later in captured.indices.dropFirst(offset + 1) { _ = try take(captured[later], index: first + later) }
                    throw error
                }
            }
            first += captured.count
            report.progress("frames", done: first, total: frames)
        }
    }

    /// One drawn frame: its errors, its pixels in `memory`, whether it counts as opaque.
    private func take(_ result: Result<CapturedFrame, Error>, index: Int) throws -> (WebMotionFrameBytes, Bool) {
        let pixels = try FrameCapture.write(try result.get(), into: memory.base, bytesPerRow: memory.bytesPerRow, scratch: scratch)
        let alpha = WebMotionPixels.alphaRange(pixels)
        let opaque = alpha.min >= WebMotionPixels.opaqueAlpha
        try note(index, hash: WebMotionPixels.digest(pixels), blank: alpha.max == 0)
        if !opaque, clearAt == nil { clearAt = request.time(ofFrame: index) }
        return (pixels, opaque)
    }

    /// A frame drawn for the second time (the pass that started over) must be the one of the first time.
    private func note(_ index: Int, hash: String, blank isBlank: Bool) throws {
        drawn += 1
        guard index < hashes.count else {
            hashes.append(hash)
            blank.append(isBlank)
            return
        }
        guard hashes[index] == hash else { throw changed(index, how: "after other frames") }
    }

    private func drawBatch(from first: Int, count: Int) async throws -> [Result<CapturedFrame, Error>] {
        var captured = [Result<CapturedFrame, Error>?](repeating: nil, count: count)
        await withTaskGroup(of: (Int, Result<CapturedFrame, Error>, Double).self) { group in
            for offset in 0..<count {
                let worker = workers[(first + offset) % workers.count]
                let t = request.time(ofFrame: first + offset)
                group.addTask { @MainActor in
                    let began = ProcessInfo.processInfo.systemUptime
                    do {
                        let frame = try await self.draw(worker, t: t)
                        return (offset, .success(frame), ProcessInfo.processInfo.systemUptime - began)
                    } catch {
                        return (offset, .failure(error), ProcessInfo.processInfo.systemUptime - began)
                    }
                }
            }
            for await (offset, frame, seconds) in group {
                captured[offset] = frame
                slowest = max(slowest, seconds)
            }
        }
        return captured.map { $0 ?? .failure(HelperFailure(description: "A frame went missing.")) }
    }

    /// One frame on one page instance, under the script and snapshot limits. The page's errors from this frame fail
    /// the render with the first one verbatim.
    private func draw(_ worker: PageWorker, t: Double) async throws -> CapturedFrame {
        let limits = request.limits
        let stamp = String(format: "%.3f", t)
        let backdrop: String? = path == .public ? "#000" : nil
        let drawn = try await guarded(t) {
            try await Deadline.within(limits.script, "Drawing the frame at t = \(stamp) s took longer than "
                + "\(Deadline.format(limits.script)) s (an endless loop in motion.frame(t)?).", time: t) {
                try await worker.draw(t: t, backdrop: backdrop)
            }
        }
        // The method can't draw here: not the page's fault, whatever the page said about it.
        if let capability = drawn.capability { throw capability }
        if let first = drawn.errors.first {
            report.addPageErrors(drawn.errors)
            throw PageFailure(check: .noPageErrors, message: first, time: t)
        }
        let late = "Capturing the frame at t = \(stamp) s took longer than \(Deadline.format(limits.snapshot)) s."
        let image = try await guarded(t) { try await Deadline.within(limits.snapshot, late, time: t) { try await worker.snapshot() } }
        guard path == .public else { return .single(image) }
        try await guarded(t) {
            try await Deadline.within(limits.script, "Changing the backdrop at t = \(stamp) s took longer than "
                + "\(Deadline.format(limits.script)) s.", time: t) { try await worker.setBackdrop("#fff") }
        }
        let white = try await guarded(t) { try await Deadline.within(limits.snapshot, late, time: t) { try await worker.snapshot() } }
        return .pair(black: image, white: white)
    }

    /// A page process that died is the page's failure (too much memory, a crash); anything else stays internal.
    private func guarded<T>(_ t: Double, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let ended as LockedNavigation.ProcessEnded {
            throw PageFailure(check: .noPageErrors, message: ended.description, time: t)
        }
    }

    /// A moment where the picture doesn't change is likely a moment nothing marks (a warning, never a failure).
    private func warnAboutStillMoments() {
        let moments = (report.moments ?? []).map { MotionMoment(name: $0.name, frame: $0.frame, time: $0.time) }
        for moment in MotionMoments.unchanged(moments, frameHashes: hashes) {
            report.momentWarnings.append("The picture doesn't change at '\(moment.name)' (t = " + String(format: "%.3f", moment.time)
                + " s): it looks the same as the frame before.")
        }
    }

    // MARK: The checks

    /// A device lost or out of memory after a page instance's last frame is still a capability failure (its frames can't be trusted).
    private func checkCapability() async throws {
        guard request.method != nil else { return }
        for worker in workers {
            if let capability = try await guarded(0, { try await worker.capabilityFailure() }) { throw capability }
        }
    }

    private func checkBlankFrames() throws {
        let verdict = WebMotionBlankFrames.verdict(blank: blank)
        report.blankFrames = verdict.blank
        guard verdict.passed else {
            throw PageFailure(check: .noBlankFrames, message: verdict.detail, time: verdict.failingFrame.map(request.time(ofFrame:)))
        }
        report.pass(.noBlankFrames, verdict.detail)
    }

    /// Sample frames drawn again, last first, each on the next page instance: a page that keeps state between frames,
    /// differs between instances or depends on what was drawn before comes out different.
    private func drawSamplesAgain() async throws {
        let picks = FramePasses.samples(frames: request.frameCount, count: request.samples)
        let start = report.elapsed
        for (done, index) in picks.reversed().enumerated() {
            let secondWorker = (index + 1) % workers.count
            let frame = try await draw(workers[secondWorker], t: request.time(ofFrame: index))
            let bytes = try FrameCapture.write(frame, into: memory.base, bytesPerRow: memory.bytesPerRow, scratch: scratch)
            guard WebMotionPixels.digest(bytes) == hashes[index] else {
                let instances = workers.count == 1 ? "on the same page instance" :
                    "first on page instance \(index % workers.count + 1), then on \(secondWorker + 1)"
                throw changed(index, how: "\(instances), after other frames")
            }
            report.progress("verify", done: done + 1, total: picks.count)
        }
        report.timing.verifySeconds = report.elapsed - start
        report.pass(.sameTwice, "\(picks.count) frame\(picks.count == 1 ? "" : "s") drawn a second time (last first, on "
            + "\(workers.count == 1 ? "the same page instance" : "another page instance")) came out identical.")
    }

    private func changed(_ index: Int, how: String) -> PageFailure {
        let t = request.time(ofFrame: index)
        return PageFailure(check: .sameTwice, message: "The frame at t = " + String(format: "%.3f", t)
            + " s came out different when drawn a second time (\(how)). A motion page must "
            + "draw only from t: no state carried between frames, randomness only from Math.random (SkyCut seeds it), "
            + "and images and fonts ready before drawing (wait for them in motion.ready).", time: t)
    }

    /// `count` frames spread evenly from the first to the last.
    static func samples(frames: Int, count: Int) -> [Int] {
        guard frames > 0, count > 0 else { return [] }
        let picks = min(count, frames)
        guard picks > 1 else { return [0] }
        let spread = (0..<picks).map { Int((Double($0) * Double(frames - 1) / Double(picks - 1)).rounded()) }
        return Array(Set(spread)).sorted()
    }
}
