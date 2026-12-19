import Carbon
import Foundation

// MARK: - Restarting macOS's compile service, on the person's click only (Neural Engine plan section 8.1)
//
// What it covers: the one place in SkyCut with administrator rights. One app-wide operation, started only with the click value
// only the two Restart… buttons can make (NeuralEngineRestartButton), never by a tool or the AI. On a thread of its own it finds the
// service's instance and its start line afresh at every click (none: nothing to stop), then calls a constant AppleScript in this
// process (NSAppleScript), so macOS's password dialog names SkyCut (a child osascript had it named "osascript", 0.18.86); the pid,
// the start line and SkyCut's own prompt are the values of that call, never source. Its shell script, as root, checks that the pid
// runs as root with the same start line (else 65: nothing stopped), that its executable is the service's (else 66) and, as its
// last step before it, the start line again, then sends `kill -9` (else 67). Hardened: it starts with an empty environment, and the
// shell macOS starts before it, with SkyCut's, runs only that hand-over and no trace. What another program of this user may have put
// there (a function named `[`, a command in PS4) takes over a plain /bin/sh; macOS's root start is expected to ignore it (read in its
// launcher's code, not tested as root), and the script doesn't rely on that (neural-engine.md item 9).
// The wait for the password is the person's: only macOS's dialog has a Cancel, SkyCut sets it no end, and nothing of SkyCut's waits
// for it, quitting least of all (the thread and its request to macOS end with the process).
// This is the only AppleScript in SkyCut's process, one at a time (`isRunning`): two made at the same moment on two threads were
// mixed up, one running the other's script (neural-engine.md item 9).
// macOS keeps the permission for that one script for up to five minutes (TN2065): every click makes a script of its own and lets go
// of it, so the next one is expected to be asked again (neural-engine.md item 9: what is certain, and what only the manual test
// shows). Asked or not, nothing but this script ever runs, and it checks its target anew.
// Outcomes apart, each only as far as a look at the instance bears it out: stopped (it ended well, the instance gone within 5 s; else
// "stop sent, still ending"), cancelled (-128), target gone (65, and it is), not verified (66, or 65 from one that isn't known to be
// gone), failed (67, the script's own word that its kill didn't go through; or any other error, which doesn't say whether a stop was
// sent, with the instance still there 5 s later). Else "can't tell": a stop, or such an error, with an instance that can't be looked
// up, and any error with one that is gone. A look-up that failed proves nothing: neither gone nor still there. Whatever the outcome,
// an instance that is gone is retired in the ledger, so SkyCut's attempts that waited on it hold nothing back.
// macOS's own text goes only to the log and get_status's restart.detail, never to the person. A second click while one runs does
// nothing.
// What it doesn't: deciding whether to offer it (the views show it while the service runs), the status (NeuralEngineMonitor), the
// words. Checks run it against a recorder in place of the script: the real runner is private, and `shared` is the only restart that
// has it.

@MainActor
final class NeuralEngineRestart {
    static let shared = NeuralEngineRestart(monitor: .shared, runner: { realRunner($0) })

    /// What calling the script came to.
    struct Answer: Equatable, Sendable {
        /// It ended well: its signal was sent.
        var done = false
        /// Else AppleScript's number for what went wrong, if it gave one: the root script's exit status (TN2065), or macOS's own.
        var number: Int?
        var text = ""
    }

    /// Calls the script with the pid, the start line and the prompt, and returns once it ended, however long the person takes.
    /// Blocking: on the restart's thread.
    typealias Runner = @Sendable (_ values: [String]) -> Answer

    nonisolated static let stopWait: Double = 5

    /// The script root runs: the pid ($1) still runs as root with the same start line ($2), its executable is the service's, the
    /// start line once more, then `kill -9`. Absolute paths only; LC_ALL=C TZ=UTC as SkyCut read the start line.
    nonisolated static let rootScript = """
        export LC_ALL=C TZ=UTC; pid="$1"; start="$2"; \
        same() { [ "$(/bin/ps -o lstart= -p "$pid" 2>/dev/null | /usr/bin/sed -e 's/^ *//' -e 's/ *$//')" = "$start" ]; }; \
        case "$pid" in ''|*[!0-9]*) exit 65 ;; esac; \
        [ "$(/bin/ps -o uid= -p "$pid" 2>/dev/null | /usr/bin/tr -d ' ')" = 0 ] || exit 65; \
        same || exit 65; \
        exe="$(/usr/sbin/lsof -a -p "$pid" -d txt -Fn 2>/dev/null | /usr/bin/sed -n 's/^n//p' | /usr/bin/head -n 1)"; \
        [ "$exe" = '\(NeuralEngineService.path)' ] || exit 66; \
        same || exit 65; \
        /bin/kill -9 "$pid" || exit 67
        """

    /// The AppleScript: a constant, whose handler takes the pid, the start line and the prompt. The shell macOS starts for it hands
    /// over at once to one with an empty environment (`env -i`), and that one runs the root script.
    nonisolated static let appleScript = """
        on \(handler)(thePID, theStart, thePrompt)
        do shell script "exec /usr/bin/env -i /bin/sh -c " & quoted form of "\(rootScript.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))" & " sh " & quoted form of thePID & " " & quoted form of theStart with prompt thePrompt with administrator privileges
        end \(handler)
        """
    nonisolated static let handler = "stopservice"

    private let monitor: NeuralEngineMonitor
    private let steps: Steps
    /// From the click to its outcome.
    private(set) var isRunning = false

    /// `find` (nil: none runs) throws, and `stillThere` is nil, when that couldn't be looked up.
    init(monitor: NeuralEngineMonitor, runner: @escaping Runner,
         find: @escaping @Sendable () throws -> (NeuralEngineState.Instance, String)? = { try NeuralEngineRestart.findService() },
         stillThere: @escaping @Sendable (NeuralEngineState.Instance) -> Bool? = { NeuralEngineService.isRunning($0) }) {
        self.monitor = monitor
        steps = Steps(ledger: monitor.ledger, runner: runner, find: find, stillThere: stillThere)
    }

    /// The person clicked Restart… (only NeuralEngineRestartButton makes a click).
    func start(_ click: NeuralEngineClick) {
        guard !isRunning else { return }
        isRunning = true
        monitor.restartChanged(.inProgress, detail: nil)
        let prompt = L10n("SkyCut wants to stop the macOS service that prepares all apps’ work for the Neural Engine; macOS starts it again when it needs it. Enter an administrator’s name and password to allow this.")
        let steps = self.steps
        let thread = Thread { [weak self] in
            let (outcome, detail) = steps.run(prompt)
            Task { @MainActor in self?.finished(outcome, detail: detail) }
        }
        thread.name = "SrtFlow.NeuralEngine.restart"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func finished(_ outcome: NeuralEngineStatusReport.Restart, detail: String) {
        isRunning = false
        NSLog("SkyCut: Neural Engine, Restart…: %@ (%@)", NeuralEngineStatusJSON.restartState(outcome), detail)
        monitor.restartChanged(outcome, detail: detail)
    }

    /// What the script's answer says by itself. Pure: the checks feed it every case. An error that isn't the script's own word (65 to
    /// 67) or the person's (-128) doesn't say whether the stop was sent: can't tell, until a look at the instance.
    nonisolated static func outcome(_ answer: Answer) -> (NeuralEngineStatusReport.Restart, String) {
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.done else { return (.stopped(checking: true), text.isEmpty ? "exit 0" : text) }
        let detail = [text, answer.number.map { "(\($0))" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        switch answer.number {
        case -128: return (.cancelled, detail)
        case 65: return (.targetGone, detail)
        case 66: return (.notVerified, detail)
        case 67: return (.failed, detail)
        default: return (.cannotTell, detail.isEmpty ? "no reason given" : detail)
        }
    }

    /// `said`, as far as a look at the instance afterwards bears it out (`runs` nil: it couldn't be looked up). Pure.
    nonisolated static func proven(_ said: NeuralEngineStatusReport.Restart, runs: Bool?) -> NeuralEngineStatusReport.Restart {
        switch (said, runs) {
        case (.stopped, true?): return .stillEnding
        case (.stopped, nil): return .cannotTell
        case (.targetGone, true?), (.targetGone, nil): return .notVerified
        case (.failed, false?): return .cannotTell
        case (.cannotTell, true?): return .failed   // whatever went wrong, it runs on
        default: return said
        }
    }

    /// One restart from the click to its outcome. Blocking, on the restart's thread: every wait has a bound but the script's, which
    /// lasts as long as the person takes, and then the root script.
    private struct Steps: Sendable {
        let ledger: NeuralEngineLedger
        let runner: Runner
        let find: @Sendable () throws -> (NeuralEngineState.Instance, String)?
        let stillThere: @Sendable (NeuralEngineState.Instance) -> Bool?

        func run(_ prompt: String) -> (NeuralEngineStatusReport.Restart, String) {
            let asked = ledger.clock()   // before its scan: what a reading finds meanwhile is newer
            let target: (NeuralEngineState.Instance, String)?
            do { target = try find() } catch { return (.notVerified, "macOS's processes couldn't be read") }
            guard let (instance, line) = target else {
                // A scan can miss it: gone only when the kernel says so of the very instance SkyCut knows.
                if let known = ledger.instance {
                    guard stillThere(known) == false else { return (.notVerified, "not found, but not known to have ended") }
                    retire(known)
                }
                return (.targetGone, "not running")
            }
            ledger.see(instance, at: asked)
            let (said, detail) = NeuralEngineRestart.outcome(runner([String(instance.pid), line, prompt]))
            // A stop has a few seconds to take effect, also one that an error may hide; what any other answer is worth shows at once.
            let runs = said == .stopped(checking: true) || said == .cannotTell ? untilGone(instance) : stillThere(instance)
            if runs == false {
                retire(instance)
            } else if case .stopped = said {
                ledger.stop(instance, gone: false)   // the stop was sent: the first reading without it says that it ended
            }
            return (NeuralEngineRestart.proven(said, runs: runs), detail)
        }

        /// Gone for good: its attempts are stale from here on, and a remembered lookup of it is dropped.
        private func retire(_ instance: NeuralEngineState.Instance) {
            NeuralEngineService.forget()
            ledger.stop(instance, gone: true)
        }

        /// Whether it still runs, looked at until it is gone or `stopWait` is over.
        private func untilGone(_ instance: NeuralEngineState.Instance) -> Bool? {
            let deadline = ProcessInfo.processInfo.systemUptime + NeuralEngineRestart.stopWait
            while true {
                let runs = stillThere(instance)
                if runs == false || ProcessInfo.processInfo.systemUptime >= deadline { return runs }
                usleep(100_000)
            }
        }
    }

    /// The running instance and its start line, read as the root script will compare it (NeuralEngineService).
    nonisolated static func findService() throws -> (NeuralEngineState.Instance, String)? {
        guard let instance = try NeuralEngineService.fresh().instance else { return nil }
        if let line = NeuralEngineService.startLine(of: instance) { return (instance, line) }
        if NeuralEngineService.isRunning(instance) == false { return nil }   // it ended in between
        throw NeuralEngineService.Unreadable()
    }

    // MARK: The script

    /// The real one. Private: only `shared` has it.
    nonisolated private static func realRunner(_ values: [String]) -> Answer { call(appleScript, values) }

    /// Calls the handler of a script made for this one call, with `values` as its parameters, and lets go of the script.
    nonisolated private static func call(_ source: String, _ values: [String]) -> Answer {
        // macOS starts a shell with SkyCut's environment. A plain one with a trace switched on there runs what PS4 says; macOS's root
        // start is expected not to, and this doesn't rely on it.
        unsetenv("SHELLOPTS")
        return autoreleasepool {
            guard let script = NSAppleScript(source: source) else { return Answer(text: "the script couldn't be made") }
            let parameters = NSAppleEventDescriptor.list()
            for (index, value) in values.enumerated() { parameters.insert(NSAppleEventDescriptor(string: value), at: index + 1) }
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                               targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
            event.setParam(parameters, forKeyword: AEKeyword(keyDirectObject))
            var problem: NSDictionary?
            let reply = script.executeAppleEvent(event, error: &problem)
            guard let problem else { return Answer(done: true, text: reply.stringValue ?? "") }
            return Answer(number: (problem[NSAppleScript.errorNumber] as? NSNumber)?.intValue,
                          text: problem[NSAppleScript.errorMessage] as? String ?? "")
        }
    }

    #if DEBUG
    /// The checks' own harmless scripts, called just as the real one is; never one that asks for an administrator's rights.
    nonisolated static func callForChecks(_ source: String, _ values: [String]) -> Answer {
        precondition(!source.contains("privileges"), "no check asks for an administrator's rights")
        return call(source, values)
    }
    #endif
}
