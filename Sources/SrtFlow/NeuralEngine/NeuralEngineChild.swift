import Darwin
import Foundation

// MARK: - One child process that always ends, and whoever waits for it always goes on (Neural Engine plan sections 3.6, 8.1)
//
// What it covers: running an executable with its output read as it comes; its end, by itself or asked for (its own deadline, from
// its start, on the thread that runs it; or SkyCut's Cancel and quitting, through its ChildHandle): SIGTERM at once, SIGKILL after
// `grace` if it is still there (to that child only, never by name or group), then at most another `grace` for macOS to deliver its
// end; and its output, waited for at most `drain` after that (a process it started can keep the pipe open long after it, as the
// restart's root script does when osascript is ended), with whether it came whole. Nothing starts once its end was asked for.
// Quitting sends the signals itself and waits until the child is known to have ended, at most `quitWait` in all; it says when that
// wasn't enough. Blocking: never on the main thread (quitting aside) or in Swift's pool (NeuralEngineMonitor's reading queue,
// NeuralWork's threads, the restart's own queue).
// What it doesn't: what to run and what its ending means (NeuralEngineService: `/bin/ps`; NeuralEngineRestart: osascript).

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

    /// How long a child asked to end has before SIGKILL, and then macOS to deliver its end.
    static let grace: Double = 1
    /// How long its output and its errors, together, may still come once it has ended.
    static let drain: Double = 1
    /// The longest SkyCut's quitting waits in all: for a start under way, SIGTERM and SIGKILL (which always has `grace` of it).
    static let quitWait: Double = 4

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
        do {
            guard try handle.start(process) else { return Ran(status: -1, finished: false, whole: false) }
        } catch {
            return Ran(status: -1, error: error.localizedDescription)
        }
        handle.wait(deadline)
        let gone = handle.stop(), limit = DispatchTime.now() + drain
        let said = output.text(by: limit)
        return Ran(status: gone ? process.terminationStatus : -1, finished: gone && process.terminationReason == .exit,
                   output: said.text, error: error.text(by: limit).text, whole: said.whole)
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

/// One child's start and end, whichever comes first: it never starts once its end was asked for, and whoever quits ends it.
final class ChildHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var isEnded = false
    private var process: Process?
    /// Held while the child is being started, so that quitting finds it or keeps it from starting, never misses it.
    private let starting = NSLock()
    /// Signalled when it ends and when its end is asked for.
    private let wake = DispatchSemaphore(value: 0)
    /// Signalled when it ends; whoever waited for that signals it again for the next.
    private let gone = DispatchSemaphore(value: 0)

    /// Its end was asked for: by SkyCut, or by its own deadline.
    var ended: Bool { lock.withLock { isEnded } }

    // MARK: The runner's side

    /// Starts it; false, with nothing started, once its end was asked for.
    func start(_ process: Process) throws -> Bool {
        starting.lock()
        defer { starting.unlock() }
        guard !ended else { return false }
        process.terminationHandler = { [gone, wake] _ in
            gone.signal()
            wake.signal()
        }
        try process.run()
        lock.withLock { self.process = process }
        return true
    }

    /// Returns once it has ended or its end was asked for; `seconds` from now its end is asked for here.
    func wait(_ seconds: Double?) {
        if wake.wait(timeout: seconds.map { .now() + $0 } ?? .distantFuture) == .timedOut { end() }
    }

    /// Whether it is known to have ended: SIGTERM if it still runs, SIGKILL after `grace` (sooner when `limit` is near), then until
    /// `limit` for macOS to tell of its end; another `grace` when no limit is given.
    @discardableResult
    func stop(by limit: DispatchTime = .now() + 2 * NeuralEngineChild.grace) -> Bool {
        guard let process = lock.withLock({ process }) else { return true }
        if process.isRunning { process.terminate() }
        if isGone(by: min(.now() + NeuralEngineChild.grace, limit - NeuralEngineChild.grace)) { return true }
        // Its own child, not reaped while it runs: the pid can't be another process's.
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        return isGone(by: limit)
    }

    private func isGone(by limit: DispatchTime) -> Bool {
        guard gone.wait(timeout: limit) == .success else { return false }
        gone.signal()
        return true
    }

    // MARK: Anyone's side

    /// Asks for its end and returns at once: its runner ends it.
    func end() {
        lock.withLock { isEnded = true }
        wake.signal()
    }

    /// SkyCut is quitting and its runner may never get to it again: nothing starts from here on, and what had started is ended here.
    /// True once it is known to have ended, or never started; false when `quitWait` went by first.
    func endForQuitting() -> Bool {
        let limit = DispatchTime.now() + NeuralEngineChild.quitWait
        end()
        guard starting.lock(before: Date().addingTimeInterval(NeuralEngineChild.quitWait - NeuralEngineChild.grace)) else { return false }
        starting.unlock()
        return stop(by: limit)
    }
}
