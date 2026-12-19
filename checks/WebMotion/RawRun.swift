import Foundation
import SrtFlowWebMotionKit

// One helper run through SkyCut's low-level runner (`WebMotionHelperProcess`), so a check can see the pids, the peak
// memory and how long it took — bounded: a run that outlives `within` (a sabotaged lock, a backstop that no longer fires)
// is stopped by killing the processes started from that helper path (only this check's own helper or fake scripts) and
// reported as timed out, instead of hanging the check until its 900 s watchdog.

struct RawRun {
    let report: WebMotionHelperProcess.Report
    let seconds: Double
    let timedOut: Bool

    var error: WebMotionRenderError? {
        do {
            _ = try WebMotionRenderer.accepted(report.outcome)
            return nil
        } catch let error as WebMotionRenderError {
            return error
        } catch {
            return nil
        }
    }

    var rejected: WebMotionResult? {
        if case .rejected(let result)? = error { return result }
        return nil
    }

    /// The attempts the page's script ran through, by its own word: one moment each (`ReachPages`), whatever came of it, an API the lock took
    /// away included; none unless the script ran to its end. "Nothing left it" proves nothing without them: a page that never loaded, or
    /// whose script stopped early, leaves nothing either. Never read from the page's errors: those are capped, and the page's markup alone
    /// can fill them (Codex CXSHOTS9).
    var attempts: Set<String> {
        guard case .finished(let result?, _, _, _) = report.outcome else { return [] }
        return Set((result.moments ?? []).map(\.name))
    }

    func attemptSummary(of all: Set<String>) -> String {
        let missing = all.subtracting(attempts).sorted()
        return "\(attempts.count) of \(all.count)" + (missing.isEmpty ? "" : ", not \(missing.joined(separator: ", ")): \(outcome)")
    }

    /// What the page tried at `port` came back as a page error, as the AI gets it.
    func triedAndBlocked(port: UInt16) -> Bool {
        (rejected?.pageErrors ?? []).contains { $0.hasPrefix("Blocked: the page tried to use http://127.0.0.1:\(port)/") }
    }

    var killed: WebMotionKill? {
        if case .killed(let kill)? = error { return kill }
        return nil
    }

    /// The helper reported its WebKit processes and every one has ended. None reported proves nothing, so it isn't enough.
    var processesEnded: Bool { !report.processes.isEmpty && report.processes.allSatisfy { !isRunning($0) } }

    /// Each reported process, its name and whether it still runs (for failure messages).
    var processSummary: String {
        report.processes.map { pid in
            "\(pid) \(WebMotionProcessIdentity.current(pid)?.name ?? "-") \(isRunning(pid) ? "RUNNING" : "ended")"
        }.joined(separator: ", ") + "; killed by SkyCut: \(report.killedLeftovers)"
    }

    /// What went wrong, for messages: timed out first, then the error.
    var outcome: String { timedOut ? "the run did not end within its bound (stopped by the check)" : String(describing: error) }
}

func runHelper(_ job: WebMotionJob, watch: WebMotionHelperProcess.Watch = .init(), within limit: Double = 90) async -> RawRun {
    let start = ProcessInfo.processInfo.systemUptime
    let helper = WebMotionRenderer.helperURL() ?? URL(fileURLWithPath: Fixture.helper)
    let expiry = Task.detached { () -> Bool in
        try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
        guard !Task.isCancelled else { return false }
        await stopProcesses(startedFrom: helper)
        return true
    }
    let report = await WebMotionHelperProcess().run(job.request(writingTo: job.output), helper: helper, watch: watch)
    expiry.cancel()
    let timedOut = await expiry.value
    try? FileManager.default.removeItem(at: job.output)
    return RawRun(report: report, seconds: elapsed(since: start), timedOut: timedOut)
}

/// `pkill -9 -f -- <path as plain text>`: the path is this check's own build product or a script in its scratch folder. Raw, a
/// "|" or "." in it would be pattern syntax: a folder named like "a|.|b" would match every process, the user's SkyCut included.
func stopProcesses(startedFrom path: URL) async {
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        process.arguments = ["-9", "-f", "--", literalProcessPattern(path.path)]
        process.terminationHandler = { _ in done.resume() }
        do { try process.run() } catch { done.resume() }
    }
}

/// A path as a POSIX extended regular expression that matches only that text: the same escaping as test_app_literal in
/// scripts/test-app-cleanup.sh (pkill compiles POSIX ERE, not ICU, so NSRegularExpression.escapedPattern does not fit).
func literalProcessPattern(_ path: String) -> String {
    var pattern = ""
    for character in path {
        if "[]\\.*^$+?(){}|".contains(character) { pattern.append("\\") }
        pattern.append(character)
    }
    return pattern
}
