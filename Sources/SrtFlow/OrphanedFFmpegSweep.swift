import Darwin
import Foundation
import os
import SrtFlowMCPKit

// MARK: - At launch: end the ffmpeg that a SkyCut which is gone left running
//
// What it does: once per launch, off the main thread and asking nothing, lists the processes (ProcessTable), picks the
// orphaned SkyCut ffmpeg (OrphanedFFmpeg.decide: which ones, and why a test app ends only its own bundle's), sends each one
// SIGTERM and, `grace` seconds later, SIGKILL if it is still there. Right before each signal it reads the process again and
// signals only while it is still the very process that was chosen (same start time, still that bundled ffmpeg, parent still
// launchd): a pid that exits can be handed to a new process. Logs one line per process it ended or left running unsure
// (subsystem com.srtflow.SrtFlow, category orphaned-ffmpeg).
// What it doesn't: choose (OrphanedFFmpeg), stop this SkyCut's own running ffmpeg (FFmpegQuitStop, at Quit), remove files.
// The window between the last read and the signal is a single system call: macOS hands out pids in order, so the same pid
// comes round again only after the counter has gone through every other free pid.
// Why (2026-12-05, docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md): an export's ffmpeg went on for 5.5 days after its
// SkyCut was force quit. Rules: docs/architecture/blocking-media-reads.md "ffmpeg never outlives SkyCut".

enum OrphanedFFmpegSweep {
    /// How long an orphan gets to stop after SIGTERM before SIGKILL.
    static let grace: TimeInterval = 3

    /// What happened to one process.
    enum Outcome: Equatable, Sendable {
        /// Gone after SIGTERM.
        case endedByTerm
        /// Still there after SIGTERM: SIGKILL ended it.
        case killed
        /// Still there after SIGKILL (stuck in the kernel): logged.
        case stillThere
        /// Not the chosen process any more when it was read again (gone, or its pid reused): nothing was sent.
        case notSignalled
        /// The signal could not be sent (errno).
        case signalFailed(Int32)
        /// Left running: unsure what it is (OrphanedFFmpeg's reason).
        case left(String)
    }

    private static let log = Logger(subsystem: "com.srtflow.SrtFlow", category: "orphaned-ffmpeg")
    private static let queue = DispatchQueue(label: "SrtFlow.OrphanedFFmpegSweep", qos: .utility)

    /// At launch, once (AppDelegate.startServices). Nothing happens for a process that is not an app bundle.
    static func startAtLaunch() {
        queue.async {
            guard let scope = OrphanedFFmpeg.Scope.current() else { return }
            let home = MCPBridge.realHomeDirectory()
            sweep(ProcessTable.records(), scope: scope, identity: { OrphanedFFmpeg.identity(ofBundle: $0, home: home) },
                  grace: grace) { outcomes in
                for (decision, outcome) in outcomes { log.notice("\(line(decision, outcome), privacy: .public)") }
            }
        }
    }

    /// The sweep over `records`: the launch passes every process, the checks only processes they started themselves (the
    /// rest is the production path: the choice, the reads before each signal, the signals). `done` runs once on the queue.
    static func sweep(
        _ records: [ProcessRecord], scope: OrphanedFFmpeg.Scope, identity: (String) -> OrphanedFFmpeg.Identity,
        grace: TimeInterval, done: @escaping @Sendable ([(OrphanedFFmpeg.Decision, Outcome)]) -> Void
    ) {
        let decisions = OrphanedFFmpeg.decide(records, scope: scope, identity: identity)
        end(decisions, grace: grace, reread: ProcessTable.record, signal: { Darwin.kill($0, $1) }, on: queue, done: done)
    }

    /// Ends the `.end` decisions (the `.leave` ones only get their outcome). `reread` and `signal` are ProcessTable.record and
    /// kill in production; the checks pass the same, on processes they started themselves. `done` runs once on `queue`.
    static func end(
        _ decisions: [OrphanedFFmpeg.Decision], grace: TimeInterval,
        reread: @escaping @Sendable (pid_t) -> ProcessRecord?, signal: @escaping @Sendable (pid_t, Int32) -> Int32,
        on queue: DispatchQueue, done: @escaping @Sendable ([(OrphanedFFmpeg.Decision, Outcome)]) -> Void
    ) {
        var settled: [(OrphanedFFmpeg.Decision, Outcome)] = []
        var terminated: [(OrphanedFFmpeg.Decision, ProcessRecord)] = []
        for decision in decisions {
            switch decision {
            case .leave(_, let reason):
                settled.append((decision, .left(reason)))
            case .end(let chosen, _):
                switch send(SIGTERM, to: chosen, reread: reread, signal: signal) {
                case nil: terminated.append((decision, chosen))
                case let outcome?: settled.append((decision, outcome))
                }
            }
        }
        let early = settled, waiting = terminated
        guard !waiting.isEmpty else { return queue.async { done(early) } }
        queue.asyncAfter(deadline: .now() + grace) {
            var settled = early
            var killed: [(OrphanedFFmpeg.Decision, ProcessRecord)] = []
            for (decision, chosen) in waiting {
                switch send(SIGKILL, to: chosen, reread: reread, signal: signal) {
                case nil: killed.append((decision, chosen))
                case .notSignalled?: settled.append((decision, .endedByTerm))
                case let outcome?: settled.append((decision, outcome))
                }
            }
            let afterTerm = settled, checking = killed
            guard !checking.isEmpty else { return done(afterTerm) }
            // SIGKILL lands at once unless the process is stuck in the kernel; look once more to say which.
            queue.asyncAfter(deadline: .now() + 0.5) {
                var settled = afterTerm
                for (decision, chosen) in checking {
                    settled.append((decision, OrphanedFFmpeg.isSame(reread(chosen.pid), as: chosen) ? .stillThere : .killed))
                }
                done(settled)
            }
        }
    }

    /// Reads the process again and sends `number` only while it is still the chosen one. nil = sent.
    private static func send(
        _ number: Int32, to chosen: ProcessRecord, reread: (pid_t) -> ProcessRecord?, signal: (pid_t, Int32) -> Int32
    ) -> Outcome? {
        guard OrphanedFFmpeg.isSame(reread(chosen.pid), as: chosen) else { return .notSignalled }
        guard signal(chosen.pid, number) != 0 else { return nil }
        let code = errno
        // Gone between the read and the signal: nothing was sent to anyone.
        return code == ESRCH ? .notSignalled : .signalFailed(code)
    }

    /// The log line for one process.
    static func line(_ decision: OrphanedFFmpeg.Decision, _ outcome: Outcome) -> String {
        switch decision {
        case .end(let record, let bundle):
            let what = "Orphaned ffmpeg \(record.pid) of \(bundle) (its SkyCut is gone)"
            switch outcome {
            case .endedByTerm: return what + ": ended with SIGTERM"
            case .killed: return what + ": ended with SIGKILL after \(Int(grace)) s"
            case .stillThere: return what + ": still running after SIGKILL"
            case .notSignalled: return what + ": gone before it was signalled"
            case .signalFailed(let code): return what + ": could not be signalled (errno \(code))"
            case .left(let reason): return what + ": left running, \(reason)"
            }
        case .leave(let record, let reason):
            return "Orphaned ffmpeg \(record.pid) (\(record.executable ?? record.name)) left running: \(reason)"
        }
    }
}
