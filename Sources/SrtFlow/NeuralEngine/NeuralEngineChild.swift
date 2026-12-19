import Darwin
import Foundation

// MARK: - One child process that always ends, and whoever waits for it always goes on (Neural Engine plan sections 3.6, 8.1)
//
// What it covers: running an executable with its output read as it comes; its end, by itself or asked for (a deadline, or
// SkyCut's Cancel, quitting or the ten-minute end through ChildHandle): SIGTERM at once, SIGKILL after `grace` if it is still
// there (to that child only, never by name or group), then at most another `grace` for macOS to deliver its end; and its output,
// waited for at most `drain` after that (a process it started can keep the pipe open long after it, as the restart's root script
// does when osascript is ended). Blocking: never on the main thread or in Swift's pool (NeuralEngineMonitor's reading queue,
// NeuralWork's threads, the restart's own queue).
// What it doesn't: what to run and what its ending means (NeuralEngineService: `/bin/ps`; NeuralEngineRestart: osascript).

enum NeuralEngineChild {
    struct Ran: Sendable, Equatable {
        var status: Int32
        /// It ended by itself, with its own exit status; not by a signal, and not left behind still running.
        var finished = true
        var output = ""
        var error = ""
    }

    /// How long a child asked to end has before SIGKILL, and then macOS to deliver its end.
    static let grace: Double = 1
    /// How long its output may still come once it has ended.
    static let drain: Double = 1

    static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                    deadline: Double? = nil, handle: ChildHandle = ChildHandle()) -> Ran {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let output = PipeReader(), error = PipeReader()
        process.standardOutput = output.pipe
        process.standardError = error.pipe
        process.standardInput = FileHandle.nullDevice
        // Signalled when it ends, and when its end is asked for.
        let wake = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            ended.signal()
            wake.signal()
        }
        do {
            try process.run()
        } catch let failure {
            return Ran(status: -1, output: output.text(within: 0), error: error.text(within: 0) + failure.localizedDescription)
        }
        handle.attach { wake.signal() }
        _ = wake.wait(timeout: deadline.map { .now() + $0 } ?? .distantFuture)
        // Its own child, not reaped while it runs: the pid can't be another process's.
        if process.isRunning { process.terminate() }
        var gone = ended.wait(timeout: .now() + grace) == .success
        if !gone {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            gone = ended.wait(timeout: .now() + grace) == .success
        }
        return Ran(status: gone ? process.terminationStatus : -1, finished: gone && process.terminationReason == .exit,
                   output: output.text(within: drain), error: error.text(within: drain))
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

        /// What came until the pipe closed, or until `seconds` passed.
        func text(within seconds: Double) -> String {
            _ = closed.wait(timeout: .now() + seconds)
            pipe.fileHandleForReading.readabilityHandler = nil
            return String(decoding: lock.withLock { data }, as: UTF8.self)
        }
    }
}

/// Asks a running child to end from elsewhere (or as soon as it starts, when asked before).
final class ChildHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var stop: (() -> Void)?
    private var isEnded = false
    private let over = DispatchSemaphore(value: 0)

    /// Its end was asked for.
    var ended: Bool { lock.withLock { isEnded } }

    /// The runner's side: what to call once its end is asked for.
    func attach(_ stop: @escaping () -> Void) {
        let now = lock.withLock { () -> Bool in
            self.stop = stop
            return isEnded
        }
        if now { stop() }
    }

    func end() {
        let stop = lock.withLock { () -> (() -> Void)? in
            isEnded = true
            return self.stop
        }
        stop?()
    }

    /// The runner returned: the child is gone (or SkyCut gave up on it).
    func finish() { over.signal() }

    /// Asks for its end and waits for it, at most `seconds`: SkyCut is quitting, and nothing of the child may outlive it.
    func end(waiting seconds: Double) {
        end()
        if over.wait(timeout: .now() + seconds) == .success { over.signal() }
    }
}
