import AppKit
import Foundation

// MARK: - Restarting macOS's compile service, on the person's click only (Neural Engine plan section 8.1)
//
// What it covers: the one place in SkyCut with administrator rights. One app-wide operation, started only with the click value
// only the two Restart… buttons can make (NeuralEngineRestartButton), never by a tool or the AI. At the click it finds the
// service's instance and its start line (none: nothing to stop); then, on its own serial queue, a child `/usr/bin/osascript`
// runs a constant script with administrator privileges and macOS's password dialog, with SkyCut's own prompt. The script, as
// root, checks that the pid runs as root with the same start line (else 65: nothing stopped), that its executable is the
// service's (else 66) and, as its last step before it, the start line again, then sends `kill -9` (else 67). Why a child: the
// authorization and its five-minute grace stay out of SkyCut, and the child can be ended: by SkyCut's Cancel, by its own ten
// minutes (counted from its start where it runs, never on the main actor), and by quitting, which waits for its end a few seconds
// at most (NeuralEngineChild).
// Outcomes apart, each only as far as it is proven: stopped (exit 0, the instance gone within 5 s; else "stop sent, still
// ending"), cancelled (-128), target gone (65, and it is), not verified (66, or 65 from one that still runs), failed (67 or
// anything else while it still runs). A child that ended without an answer of its own (Cancel, the ten minutes) proves nothing
// about a root script it had started: cancelled only when a whole list of the processes has none of this restart's any more and
// the same instance still runs, else "can't tell". A list that came in part and a look-up that failed prove nothing: never
// cancelled, never gone. Whatever the outcome, an instance that is gone is retired in the ledger, so SkyCut's attempts that
// waited on it hold nothing back.
// osascript's own text goes only to the log and get_status's restart.detail, never to the person. A second click while one runs
// does nothing.
// What it doesn't: deciding whether to offer it (the views show it while the service runs), the status (NeuralEngineMonitor),
// the words, ending a child (NeuralEngineChild). Checks run it against a recorder in place of osascript: the real runner is
// private, and `shared` is the only restart that has it.

@MainActor
final class NeuralEngineRestart {
    static let shared = NeuralEngineRestart(monitor: .shared, runner: { realRunner($0, $1, $2, $3) })

    typealias Ran = NeuralEngineChild.Ran
    /// Runs osascript with these arguments and returns when it ends (or is ended: through the handle, or `seconds` after its
    /// start). Blocking: on the restart's queue.
    typealias Runner = @Sendable (_ executable: String, _ arguments: [String], _ seconds: Double, _ child: ChildHandle) -> Ran

    nonisolated static let osascript = "/usr/bin/osascript"
    nonisolated static let stopWait: Double = 5
    /// How long after its start the child ends itself (10 minutes; checks shorten it).
    var maximum: Double = 600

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

    /// The AppleScript osascript runs: its arguments are the pid, the start line and the prompt.
    nonisolated static let appleScript = [
        "on run argv",
        "do shell script \"/bin/sh -c \" & quoted form of \"\(rootScript.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" & \" sh \" & quoted form of (item 1 of argv) & \" \" & quoted form of (item 2 of argv) with prompt (item 3 of argv) with administrator privileges",
        "end run",
    ]

    private let monitor: NeuralEngineMonitor
    private let steps: Steps
    private let queue = DispatchQueue(label: "SrtFlow.NeuralEngine.restart", qos: .userInitiated)
    private var child: ChildHandle?
    private var quitObserver: NSObjectProtocol?

    /// `find` (nil: none runs) throws, and `stillThere` and `scriptRuns` are nil, when that couldn't be looked up.
    init(monitor: NeuralEngineMonitor, runner: @escaping Runner,
         find: @escaping @Sendable () throws -> (NeuralEngineState.Instance, String)? = { try NeuralEngineRestart.findService() },
         stillThere: @escaping @Sendable (NeuralEngineState.Instance) -> Bool? = { NeuralEngineService.isRunning($0) },
         scriptRuns: @escaping @Sendable (_ startLine: String) -> Bool? = { NeuralEngineRestart.rootScriptRuns($0) }) {
        self.monitor = monitor
        steps = Steps(ledger: monitor.ledger, runner: runner, find: find, stillThere: stillThere, scriptRuns: scriptRuns)
    }

    var isRunning: Bool { child != nil }

    /// The person clicked Restart… (only NeuralEngineRestartButton makes a click).
    func start(_ click: NeuralEngineClick) {
        guard child == nil else { return }
        let handle = ChildHandle()
        child = handle
        monitor.restartChanged(.waitingForPassword, detail: nil)
        let prompt = L10n("SkyCut wants to stop the part of macOS that prepares work for the Neural Engine; macOS starts it again when it needs it. Enter an administrator’s name and password to allow this.")
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            if !handle.endForQuitting() { NSLog("SkyCut: quitting before osascript is known to have ended") }
        }
        let steps = self.steps, maximum = self.maximum
        queue.async { [weak self] in
            let (outcome, detail) = steps.run(handle, prompt: prompt, within: maximum)
            Task { @MainActor in self?.finished(handle, outcome, detail: detail) }
        }
    }

    /// SkyCut's Cancel: ends the child (the system dialog goes with it).
    func cancel() {
        child?.end()
    }

    private func finished(_ handle: ChildHandle, _ outcome: NeuralEngineStatusReport.Restart, detail: String) {
        guard child === handle else { return }
        child = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        NSLog("SkyCut: Neural Engine, Restart…: %@ (%@)", NeuralEngineStatusJSON.restartState(outcome), detail)
        monitor.restartChanged(outcome, detail: detail)
    }

    /// What the child's ending says. Pure: the checks feed it every case. `cannotTell`: it gave no answer of its own.
    nonisolated static func outcome(_ ran: Ran, ended: Bool) -> (NeuralEngineStatusReport.Restart, String) {
        let detail = [ran.error, ran.output].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .joined(separator: " ")
        if ran.finished, ran.status == 0 { return (.stopped(checking: true), detail.isEmpty ? "exit 0" : detail) }
        // osascript prints a failed script's error as "execution error: <text> (<number>)" and exits 1.
        let number = ran.error.range(of: #"\((-?[0-9]+)\)\s*$"#, options: .regularExpression)
            .map { String(ran.error[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "() \n")) }.flatMap { Int($0) }
        switch number {
        case -128: return (.cancelled, detail)
        case 65: return (.targetGone, detail)
        case 66: return (.notVerified, detail)
        case 67: return (.failed, detail)
        default:
            if ended || !ran.finished { return (.cannotTell, detail.isEmpty ? (ended ? "ended by SkyCut" : "ended by a signal") : detail) }
            return (.failed, detail.isEmpty ? "exit \(ran.status)" : detail)
        }
    }

    /// One restart from the click to its outcome. Blocking, every wait with a bound: on the restart's queue.
    private struct Steps: Sendable {
        let ledger: NeuralEngineLedger
        let runner: Runner
        let find: @Sendable () throws -> (NeuralEngineState.Instance, String)?
        let stillThere: @Sendable (NeuralEngineState.Instance) -> Bool?
        let scriptRuns: @Sendable (_ startLine: String) -> Bool?

        func run(_ handle: ChildHandle, prompt: String, within seconds: Double) -> (NeuralEngineStatusReport.Restart, String) {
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
            guard !handle.ended else { return (.cancelled, "cancelled before the dialog") }
            let script = NeuralEngineRestart.appleScript.flatMap { ["-e", $0] }
            let ran = runner(NeuralEngineRestart.osascript, script + [String(instance.pid), line, prompt], seconds, handle)
            let (said, detail) = NeuralEngineRestart.outcome(ran, ended: handle.ended)
            var outcome = proven(said, instance: instance, line: line, ended: handle.ended)
            if stillThere(instance) == false {
                if said == .cannotTell { outcome = .cannotTell }   // seen a moment ago, gone now: its stop may have been on the way
                retire(instance)
            } else if case .stopped = said {
                ledger.stop(instance, gone: false)   // the stop was sent: the first reading without it says that it ended
            }
            return (outcome, detail)
        }

        /// What the child's ending says, as far as a look at the instance and at the processes bears it out.
        private func proven(_ said: NeuralEngineStatusReport.Restart, instance: NeuralEngineState.Instance, line: String,
                            ended: Bool) -> NeuralEngineStatusReport.Restart {
            switch said {
            case .stopped where !holds({ stillThere(instance) == false }):
                return stillThere(instance) == nil ? .cannotTell : .stillEnding
            case .targetGone where stillThere(instance) != false:
                return .notVerified
            case .failed where stillThere(instance) == false:
                return .cannotTell
            case .cannotTell where holds({ scriptRuns(line) == false }) && stillThere(instance) == true:
                // None of this restart's root script is left (no other can start: the child is gone) and the same instance runs.
                return ended ? .cancelled : .failed
            default:
                return said
            }
        }

        /// Gone for good: its attempts are stale from here on, and a remembered lookup of it is dropped.
        private func retire(_ instance: NeuralEngineState.Instance) {
            NeuralEngineService.forget()
            ledger.stop(instance, gone: true)
        }

        /// Whether `condition` comes true within `stopWait`.
        private func holds(_ condition: () -> Bool) -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + NeuralEngineRestart.stopWait
            while !condition() {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
                usleep(100_000)
            }
            return true
        }
    }

    /// The running instance and its start line, read as the root script will compare it (NeuralEngineService).
    nonisolated static func findService() throws -> (NeuralEngineState.Instance, String)? {
        guard let instance = try NeuralEngineService.fresh().instance else { return nil }
        if let line = NeuralEngineService.startLine(of: instance) { return (instance, line) }
        if NeuralEngineService.isRunning(instance) == false { return nil }   // it ended in between
        throw NeuralEngineService.Unreadable()
    }

    /// Whether anything of a restart's script for the instance with this start line still runs, from every process's arguments:
    /// the root shells, or the child's copy about to become one; nil when they couldn't all be read.
    nonisolated static func rootScriptRuns(_ startLine: String) -> Bool? {
        NeuralEngineService.run("/bin/ps", ["-axww", "-o", "stat=,command="]).flatMap { scriptRuns(in: $0, startLine) }
    }

    /// Pure: the checks feed it lists. While a process starts or ends, `ps` lists it without its arguments, "R (sh)": that one
    /// may be the script's. A dead one its parent hasn't taken note of ("Z <defunct>") runs nothing.
    nonisolated static func scriptRuns(in list: String, _ startLine: String) -> Bool? {
        let rows = list.split(separator: "\n").filter { !$0.hasPrefix("Z") }
        if rows.contains(where: { $0.contains(scriptMark) && $0.contains(startLine) }) { return true }
        let unread = rows.contains { $0.range(of: #"^\S+\s+\("#, options: .regularExpression) != nil }
        return rows.isEmpty || unread ? nil : false
    }

    /// A piece of the root script that no quoting changes: in osascript's arguments and in the root shells'.
    nonisolated static let scriptMark = "-d txt -Fn 2>/dev/null"

    /// The real child. Private: only `shared` has it.
    nonisolated private static func realRunner(_ executable: String, _ arguments: [String], _ seconds: Double, _ handle: ChildHandle) -> Ran {
        NeuralEngineChild.run(executable, arguments, deadline: seconds, handle: handle)
    }
}
