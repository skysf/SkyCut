import Foundation
import SrtFlowWebMotionKit

// MARK: - Drawing frames on page instances, under the limits
//
// Owns: one frame on one page instance (the script and snapshot limits, the public alpha path's second snapshot, the page's
// errors failing the render verbatim, a capability failure stopping it as one), several frames at once (one per page
// instance, results in order, the slowest one timed), a page process that died counting as the page's failure, the "same t
// twice" failure's words, and the capability check after a page instance's last frame. Used by the whole-movie pass
// (`FramePasses`) and by composites (`CompositeRun`). Does not own: which frames are drawn, what becomes of them.

@MainActor
final class FrameDrawer {
    private let request: WebMotionRequest
    private let path: WebMotionAlphaPath
    private let report = HelperReport.shared
    private(set) var slowest = 0.0

    init(request: WebMotionRequest, path: WebMotionAlphaPath) {
        self.request = request
        self.path = path
    }

    /// Each (page instance, t) drawn at once; results in the order given.
    func batch(_ jobs: [(worker: PageWorker, t: Double)]) async -> [Result<CapturedFrame, Error>] {
        var captured = [Result<CapturedFrame, Error>?](repeating: nil, count: jobs.count)
        await withTaskGroup(of: (Int, Result<CapturedFrame, Error>, Double).self) { group in
            for (offset, job) in jobs.enumerated() {
                group.addTask { @MainActor in
                    let began = ProcessInfo.processInfo.systemUptime
                    do {
                        let frame = try await self.draw(job.worker, t: job.t)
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
    func draw(_ worker: PageWorker, t: Double) async throws -> CapturedFrame {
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
    func guarded<T>(_ t: Double, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let ended as LockedNavigation.ProcessEnded {
            throw PageFailure(check: .noPageErrors, message: ended.description, time: t)
        }
    }

    /// A device lost or out of memory after a page instance's last frame is still a capability failure (its frames can't be trusted).
    func checkCapability(_ workers: [PageWorker]) async throws {
        guard request.method != nil else { return }
        for worker in workers {
            if let capability = try await guarded(0, { try await worker.capabilityFailure() }) { throw capability }
        }
    }

    /// "Same t twice" failed for frame `index`.
    func changed(_ index: Int, how: String) -> PageFailure {
        let t = request.time(ofFrame: index)
        return PageFailure(check: .sameTwice, message: "The frame at t = " + String(format: "%.3f", t)
            + " s came out different when drawn a second time (\(how)). A motion page must "
            + "draw only from t: no state carried between frames, randomness only from Math.random (SkyCut seeds it), "
            + "and images and fonts ready before drawing (wait for them in motion.ready).", time: t)
    }
}
