import Darwin
import Foundation
import os
import SrtFlowCore

// MARK: - A normal Quit stops every ffmpeg SkyCut started and removes each job's own unfinished files
//
// What it does: every ffmpeg job SkyCut starts is admitted here before it starts and let go once it has exited (FFmpegProcess,
// which the export, Compress / Burn In, the Burn In preview, the Sky Studio copy and the upscale's sound use, and the still
// conversion's own launch, StillImageClipFactory). Every job holds here the files that are its own while they are
// unfinished (the export's workspace, a Compress / Burn In claim, a conversion's private file). At
// applicationWillTerminate, after the quit flow, `stopAll` refuses any new ffmpeg, stops the running ones (each run's own
// cancel: SIGTERM; then SIGKILL to whatever still runs after `termGrace`) and removes the held files off the main thread,
// all within one short `deadline`. It asks nothing (quitting during an export stays silent).
// A held file is removed only as what it is: a private file only while it is still a regular file at its path, a claim only
// while it is still the file the job created (ExclusivePlacement.discard), a temporary folder only when it is a real folder
// named SrtFlow-… straight in the temporary directory. Nothing else is ever removed.
// What it doesn't: ffmpeg that a SkyCut which is gone left running (OrphanedFFmpegSweep, at the next launch); the two short
// reads that end by themselves and write nothing: the engine probe's `-version` / `-filters` (FFmpegRuntimeProbe owns those
// children, with its own 5 s deadline and waitpid) and MediaProbe's `ffmpeg -i` (exits once it has read the file's header;
// one stuck on a drive that never answers is ended by the next launch's sweep); Restart and Update's wait for exports
// (AppUpdateBusy, unchanged).
// Why (2026-12-05, docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md): only Compress / Burn In stopped their ffmpeg at Quit;
// an editor export's ffmpeg went on as an orphan. Rules: docs/architecture/blocking-media-reads.md "ffmpeg never outlives
// SkyCut".

final class FFmpegQuitStop: @unchecked Sendable {
    static let shared = FFmpegQuitStop()

    /// The most the whole quit stop waits, on the main thread at applicationWillTerminate.
    static let deadline: TimeInterval = 2
    /// How long ffmpeg gets after SIGTERM before SIGKILL (a graceful stop rewrites a fast-start file: no use, it is removed).
    static let termGrace: TimeInterval = 0.5

    /// A file a job made for itself, held while it is unfinished.
    enum OwnFile: Sendable {
        /// A file under a private name of the job's own: removed only while it is still a regular file there.
        case privateFile(URL)
        /// A folder the job made straight in the temporary directory, named SrtFlow-… (the export's workspace, a preview's).
        case temporaryFolder(URL)
        /// A Compress / Burn In claim: removed only while it is still the file the job created.
        case claim(ExclusivePlacement.Claim)
    }

    struct Ticket: Hashable, Sendable {
        fileprivate let id: Int
    }

    /// What one stop did.
    struct Report: Equatable, Sendable {
        /// Running when the stop began.
        var running = 0
        /// Still running after `termGrace`, so sent SIGKILL.
        var killed = 0
        /// Still running when the stop gave up waiting.
        var stillRunning = 0
        /// Held files removed, and those not removed (not theirs any more, or the drive did not answer in time).
        var removed = 0
        var notRemoved = 0
        var isEmpty: Bool { running == 0 && removed == 0 && notRemoved == 0 }
    }

    private struct Run {
        let process: Process
        let stop: @Sendable () -> Void
    }

    private let lock = NSLock()
    private var quitting = false
    private var counter = 0
    private var runs: [Int: Run] = [:]
    private var held: [Int: [OwnFile]] = [:]
    private static let log = Logger(subsystem: "com.srtflow.SrtFlow", category: "ffmpeg-quit")

    /// The checks make their own; everything in SkyCut uses `shared`.
    init() {}

    // MARK: - ffmpeg

    /// Before `process` starts: from now on a quit stops it, with `stop` first (SIGTERM through the run's own cancel), then
    /// SIGKILL. nil once SkyCut is quitting: the caller must not start it.
    func admit(_ process: Process, stop: @escaping @Sendable () -> Void) -> Ticket? {
        lock.lock()
        defer { lock.unlock() }
        guard !quitting else { return nil }
        counter += 1
        runs[counter] = Run(process: process, stop: stop)
        return Ticket(id: counter)
    }

    /// The admitted process has exited, or never started.
    func exited(_ ticket: Ticket) {
        lock.lock()
        runs[ticket.id] = nil
        lock.unlock()
    }

    // MARK: - The jobs' own files

    /// Holds `files` until `release`: a quit meanwhile removes them.
    func hold(_ files: [OwnFile]) -> Ticket {
        lock.lock()
        defer { lock.unlock() }
        counter += 1
        held[counter] = files
        return Ticket(id: counter)
    }

    /// The files are finished (handed over) or already removed by their job.
    func release(_ ticket: Ticket) {
        lock.lock()
        held[ticket.id] = nil
        lock.unlock()
    }

    // MARK: - Quit

    /// applicationWillTerminate, after the quit flow: no ffmpeg starts any more, the running ones stop, the held files go.
    @discardableResult
    func stopAll(deadline: TimeInterval = FFmpegQuitStop.deadline) -> Report {
        lock.lock()
        quitting = true
        lock.unlock()
        let report = stopRunning(deadline: deadline)
        if !report.isEmpty {
            Self.log.notice("""
                Quit: \(report.running, privacy: .public) ffmpeg stopped (\(report.killed, privacy: .public) with SIGKILL, \
                \(report.stillRunning, privacy: .public) still running), \(report.removed, privacy: .public) own files removed, \
                \(report.notRemoved, privacy: .public) not
                """)
        }
        return report
    }

    /// Stops what runs now and removes what is held now, within `deadline`; new runs are still admitted (the checks call
    /// this; a quit calls `stopAll`).
    func stopRunning(deadline: TimeInterval = FFmpegQuitStop.deadline) -> Report {
        let end = Date(timeIntervalSinceNow: deadline)
        var report = Report()
        let started = snapshot()
        report.running = started.filter(\.process.isRunning).count
        for run in started { run.stop() }
        wait(until: min(end, Date(timeIntervalSinceNow: Self.termGrace))) { self.runningCount() == 0 }
        // Runs admitted meanwhile too: their own cancel already stopped them from starting or terminates them at start.
        // `isRunning` stays true until Foundation has reaped the child, so its pid is still this child's: the only window is
        // the call itself (macOS hands out pids in order).
        for run in snapshot() where run.process.isRunning {
            let pid = run.process.processIdentifier
            if pid > 0, Darwin.kill(pid, SIGKILL) == 0 { report.killed += 1 }
        }
        if report.killed > 0 { wait(until: min(end, Date(timeIntervalSinceNow: Self.termGrace))) { self.runningCount() == 0 } }
        report.stillRunning = runningCount()
        let files = heldNow()
        let removed = Removal()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            for file in files where Self.remove(file) { removed.count() }
        }
        _ = group.wait(timeout: .now() + max(0, end.timeIntervalSinceNow))
        report.removed = removed.total
        report.notRemoved = files.count - report.removed
        return report
    }

    // MARK: - Removing a job's own file

    /// Removes `file` as what it is, and nothing else. True when it is gone.
    static func remove(_ file: OwnFile) -> Bool {
        switch file {
        case .privateFile(let url):
            // CloudResultPlace.removePrivateFile's rule, written out because the checks that compile StillImageClipFactory or
            // FFmpegProcess on their own don't build the cloud code: by name, only a regular file, never a link's target.
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return true }
            guard info.st_mode & S_IFMT == S_IFREG else { return false }
            return unlink(url.path) == 0 || errno == ENOENT
        case .temporaryFolder(let url):
            guard isOwnTemporaryFolder(url) else { return false }
            try? FileManager.default.removeItem(at: url)
            return !FileManager.default.fileExists(atPath: url.path)
        case .claim(let claim):
            ExclusivePlacement.discard(claim)
            var info = stat()
            return lstat(claim.url.path, &info) != 0
        }
    }

    /// A real folder (not a link) named SrtFlow-… straight in the temporary directory: the only folders a quit removes.
    static func isOwnTemporaryFolder(_ url: URL) -> Bool {
        var info = stat()
        guard url.lastPathComponent.hasPrefix("SrtFlow-"), lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let parent = resolved(url.deletingLastPathComponent().path),
              let temporary = resolved(FileManager.default.temporaryDirectory.path) else { return false }
        return parent == temporary
    }

    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    // MARK: - What runs and what is held now (the stop, the log, the checks)

    /// How many admitted runs are running now.
    func runningCount() -> Int { snapshot().filter(\.process.isRunning).count }

    /// The files held now (the checks find an export's workspace with it).
    func heldNow() -> [OwnFile] {
        lock.lock()
        defer { lock.unlock() }
        return held.values.flatMap { $0 }
    }

    private func snapshot() -> [Run] {
        lock.lock()
        defer { lock.unlock() }
        return Array(runs.values)
    }

    /// Polls `done` until it holds or `limit` passes (a few short sleeps on the quitting main thread).
    private func wait(until limit: Date, _ done: () -> Bool) {
        while !done(), Date() < limit { usleep(5_000) }
    }
}

/// How many held files a stop removed (written on the removal queue, read once it is done or the deadline passed).
private final class Removal: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func count() { lock.lock(); value += 1; lock.unlock() }
    var total: Int { lock.lock(); defer { lock.unlock() }; return value }
}
