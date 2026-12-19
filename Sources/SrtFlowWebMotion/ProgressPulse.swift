import Foundation
import SrtFlowWebMotionKit

// MARK: - Progress from work done off the main thread
//
// Owns: a count that work on another queue (hashing a movie, joining or comparing its samples, decoding frames) advances,
// and a timer on the main run loop that turns each advance into a progress event. SkyCut stops a helper that sends nothing
// for longer than its slowest single step allows (docs/architecture/web-motion-renderer.md, section 5); a long read of a big
// movie is work, not a stall, while a read that hangs advances nothing and sends nothing, so the backstop still catches it.
// Long reads also leave the main thread free, so the helper's own time limits fire on time. Does not own: the work.

final class ProgressPulse: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Called from any queue as work gets done.
    func advance(by steps: Int = 1) {
        lock.lock()
        count += steps
        lock.unlock()
    }

    private var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// Runs `work` while a progress event goes out each half second in which it advanced.
    @MainActor
    func reporting<T>(_ stage: String, total: Int, _ work: () async throws -> T) async rethrows -> T {
        var sent = current
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [self] _ in
            MainActor.assumeIsolated {
                let now = current
                guard now != sent else { return }
                sent = now
                HelperReport.shared.progress(stage, done: min(now, total), total: total)
            }
        }
        defer { timer.invalidate() }
        return try await work()
    }
}

@MainActor
enum MovieHashing {
    /// The whole movie's SHA-256 and size, read on a queue of its own (progress in megabytes).
    static func digest(of url: URL) async throws -> (digest: String, bytes: Int64) {
        let pulse = ProgressPulse()
        let megabytes = Int(((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0) / 1_048_576)
        return try await pulse.reporting("hash", total: max(megabytes, 1)) {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try WebMotionMovieDigest.sha256(of: url) { pulse.advance(by: Int($0 / 1_048_576)) } })
                }
            }
        }
    }
}
