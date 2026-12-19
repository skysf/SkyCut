import Darwin
import Foundation

// MARK: - One child process that always ends, and whoever waits for it always goes on (Neural Engine plan section 3.6)
//
// What it covers: running an executable with its output read as it comes; its end, by itself or at its deadline (counted from its
// start, on the thread that runs it): SIGTERM at once, SIGKILL after `grace` if it is still there (to that child only, never by name
// or group), then at most another `grace` for macOS to tell of its end; and its output, waited for at most `drain` after that (a
// process it started can keep the pipe open long after it), with whether it came whole. Blocking: never on the main thread or in
// Swift's pool (NeuralEngineMonitor's reading queue, NeuralWork's threads, the restart's own thread).
// What it doesn't: what to run and what its ending means (NeuralEngineService: `/bin/ps`); the restart's script, which runs in
// SkyCut itself (NeuralEngineRestart).

enum NeuralEngineChild {
    struct Ran: Sendable, Equatable {
        var status: Int32
        /// It ended by itself, with its own exit status; not by a signal, not left behind still running, and not never started.
        var finished = true
        var output = ""
        var error = ""
        /// `output` is all of it: its pipe came to its end. What is missing from a part proves nothing.
        var whole = true
    }

    /// How long a child past its deadline has before SIGKILL, and then macOS to tell of its end.
    static let grace: Double = 1
    /// How long its output and its errors, together, may still come once it has ended.
    static let drain: Double = 1

    static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil, deadline: Double? = nil) -> Ran {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let output = PipeReader(), error = PipeReader(), gone = DispatchSemaphore(value: 0)
        process.standardOutput = output.pipe
        process.standardError = error.pipe
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { _ in gone.signal() }
        do { try process.run() } catch {
            return Ran(status: -1, finished: false, error: error.localizedDescription, whole: false)
        }
        let ended = gone.wait(timeout: deadline.map { .now() + $0 } ?? .distantFuture) == .success || stop(process, gone)
        let limit = DispatchTime.now() + drain
        let said = output.text(by: limit)
        return Ran(status: ended ? process.terminationStatus : -1, finished: ended && process.terminationReason == .exit,
                   output: said.text, error: error.text(by: limit).text, whole: said.whole)
    }

    /// Ends it; whether it is known to have ended (`gone`, signalled by its termination handler) within twice `grace`.
    static func stop(_ process: Process, _ gone: DispatchSemaphore) -> Bool {
        if process.isRunning { process.terminate() }
        if gone.wait(timeout: .now() + grace) == .success { return true }
        // Its own child, not reaped while it runs: the pid can't be another process's.
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        return gone.wait(timeout: .now() + grace) == .success
    }

    /// Collects a pipe as it fills, so a child never blocks on a full one and nobody blocks on one that stays open.
    private final class PipeReader: @unchecked Sendable {
        let pipe = Pipe()
        private let lock = NSLock()
        private var data = Data()
        private let closed = DispatchSemaphore(value: 0)

        init() {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard let self, !chunk.isEmpty else {
                    handle.readabilityHandler = nil
                    self?.closed.signal()
                    return
                }
                lock.withLock { self.data.append(chunk) }
            }
        }

        /// What came until the pipe closed, or until `limit` (then not the whole of it).
        func text(by limit: DispatchTime) -> (text: String, whole: Bool) {
            let whole = closed.wait(timeout: limit) == .success
            pipe.fileHandleForReading.readabilityHandler = nil
            return (String(decoding: lock.withLock { data }, as: UTF8.self), whole)
        }
    }
}
