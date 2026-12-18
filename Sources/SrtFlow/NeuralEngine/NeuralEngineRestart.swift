import AppKit
import Foundation

// MARK: - Restarting macOS's compile service, on the person's click only (Neural Engine plan section 8.1)
//
// What it covers: the one place in SkyCut with administrator rights. One app-wide operation, started only by the two Restart…
// buttons through a click value only they can make (NeuralEngineRestartButton), never by a tool or the AI. At the click it
// finds the service's instance and its start line (none: nothing to stop); then, on its own serial queue, a child
// `/usr/bin/osascript` runs a constant script with administrator privileges and macOS's password dialog, with SkyCut's own
// prompt. The script, as root, checks just before signalling that the pid still runs as root with the same start line (else
// 65: nothing stopped), that its executable is the service's (else 66), then sends `kill -9` (else 67). Why a child: the
// authorization and its five-minute grace stay out of SkyCut, and the child can be ended: SkyCut's Cancel, quitting, or ten
// minutes end it. Outcomes apart: stopped (exit 0, the instance gone within 5 s; else "stop sent, still ending"), cancelled
// (-128), target gone (65), not verified (66), failed (67 or anything else). osascript's own text goes only to the log and
// get_status's restart.detail, never to the person. A second click while one runs does nothing.
// What it doesn't: deciding whether to offer it (the views show it while the service runs), the status (NeuralEngineMonitor),
// the words. Checks run it against a recorder in place of osascript (`runner`), never the real one.

@MainActor
final class NeuralEngineRestart {
    static let shared = NeuralEngineRestart(monitor: .shared)

    /// What the child returned: its exit status and what it printed.
    struct Ran: Sendable, Equatable {
        var status: Int32
        var output: String
        var error: String
    }

    /// Runs osascript with these arguments and returns when it ends (or is ended). `end` ends it. Blocking: on the restart's queue.
    typealias Runner = @Sendable (_ executable: String, _ arguments: [String], _ child: ChildHandle) -> Ran

    nonisolated static let osascript = "/usr/bin/osascript"
    nonisolated static let stopWait: Double = 5
    /// After this the child ends itself (10 minutes; checks shorten it).
    var maximum: Duration = .seconds(600)

    /// The script root runs: the pid ($1) still runs as root with the same start line ($2), its executable is the service's,
    /// then `kill -9`. Absolute paths only; LC_ALL=C TZ=UTC as SkyCut read the start line.
    nonisolated static let rootScript = """
        export LC_ALL=C TZ=UTC; pid="$1"; start="$2"; \
        case "$pid" in ''|*[!0-9]*) exit 65 ;; esac; \
        [ "$(/bin/ps -o uid= -p "$pid" 2>/dev/null | /usr/bin/tr -d ' ')" = 0 ] || exit 65; \
        [ "$(/bin/ps -o lstart= -p "$pid" 2>/dev/null | /usr/bin/sed -e 's/^ *//' -e 's/ *$//')" = "$start" ] || exit 65; \
        exe="$(/usr/sbin/lsof -a -p "$pid" -d txt -Fn 2>/dev/null | /usr/bin/sed -n 's/^n//p' | /usr/bin/head -n 1)"; \
        [ "$exe" = '\(NeuralEngineService.path)' ] || exit 66; \
        /bin/kill -9 "$pid" || exit 67
        """

    /// The AppleScript osascript runs: its arguments are the pid, the start line and the prompt.
    nonisolated static let appleScript = [
        "on run argv",
        "do shell script \"/bin/sh -c \" & quoted form of \"\(rootScript.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" & \" sh \" & quoted form of (item 1 of argv) & \" \" & quoted form of (item 2 of argv) with prompt (item 3 of argv) with administrator privileges",
        "end run",
    ]

    private let monitor: NeuralEngineMonitor
    private let runner: Runner
    private let find: @Sendable () -> (NeuralEngineState.Instance, String)?
    private let stillThere: @Sendable (NeuralEngineState.Instance) -> Bool
    private let queue = DispatchQueue(label: "SrtFlow.NeuralEngine.restart", qos: .userInitiated)
    private var child: ChildHandle?
    private var timeout: Task<Void, Never>?
    private var quitObserver: NSObjectProtocol?

    init(monitor: NeuralEngineMonitor, runner: @escaping Runner = { NeuralEngineRestart.runChild($0, $1, $2) },
         find: @escaping @Sendable () -> (NeuralEngineState.Instance, String)? = { NeuralEngineRestart.findService() },
         stillThere: @escaping @Sendable (NeuralEngineState.Instance) -> Bool = { NeuralEngineService.instance(of: $0.pid) == $0 }) {
        self.monitor = monitor
        self.runner = runner
        self.find = find
        self.stillThere = stillThere
    }

    var isRunning: Bool { child != nil }

    /// The person clicked Restart… (only NeuralEngineRestartButton makes a click).
    func start(_ click: NeuralEngineClick) {
        begin()
    }

    /// The restart itself. Called only by `start` in the App (checks/neural-engine-wiring.sh), and by the checks on an instance
    /// whose runner is a recorder.
    func begin() {
        guard child == nil else { return }
        let handle = ChildHandle()
        child = handle
        monitor.restartChanged(.waitingForPassword, detail: nil)
        let find = self.find
        let prompt = L10n("SkyCut wants to restart the Neural Engine. Enter an administrator’s name and password to allow this.")
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            handle.end()
        }
        let maximum = self.maximum
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: maximum)
            guard !Task.isCancelled, let self, self.child === handle else { return }
            handle.end()
        }
        let runner = self.runner
        let stillThere = self.stillThere
        queue.async { [weak self] in
            guard let (instance, line) = find() else {
                Task { @MainActor in self?.finished(handle, .targetGone, detail: "not running") }
                return
            }
            if handle.ended {
                Task { @MainActor in self?.finished(handle, .cancelled, detail: "cancelled before the dialog") }
                return
            }
            let arguments = Self.appleScript.flatMap { ["-e", $0] } + [String(instance.pid), line, prompt]
            let ran = runner(Self.osascript, arguments, handle)
            let (outcome, detail) = Self.outcome(ran, ended: handle.ended)
            var final = outcome
            if outcome == .stopped(checking: true) {
                // Stopped only once the instance is gone (or replaced) within 5 s; else the signal was sent and it is still ending.
                let deadline = ProcessInfo.processInfo.systemUptime + Self.stopWait
                while stillThere(instance), ProcessInfo.processInfo.systemUptime < deadline { usleep(100_000) }
                if stillThere(instance) { final = .stillEnding }
            }
            Task { @MainActor in self?.finished(handle, final, detail: detail) }
        }
    }

    /// SkyCut's Cancel: ends the child (the system dialog goes with it); nothing was stopped.
    func cancel() {
        child?.end()
    }

    /// SkyCut quits: the child ends with it (the willTerminate observer does the same).
    func appWillQuit() {
        child?.end()
    }

    private func finished(_ handle: ChildHandle, _ outcome: NeuralEngineStatusReport.Restart, detail: String) {
        guard child === handle else { return }
        child = nil
        timeout?.cancel()
        timeout = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        NSLog("SkyCut: Neural Engine restart: %@ (%@)", NeuralEngineStatusJSON.restartState(outcome), detail)
        monitor.restartChanged(outcome, detail: detail)
    }

    /// What the child's ending means. Pure: the checks feed it every case.
    nonisolated static func outcome(_ ran: Ran, ended: Bool) -> (NeuralEngineStatusReport.Restart, String) {
        let detail = [ran.error, ran.output].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .joined(separator: " ")
        if ended, ran.status != 0 { return (.cancelled, detail.isEmpty ? "ended by SkyCut" : detail) }
        if ran.status == 0 { return (.stopped(checking: true), detail.isEmpty ? "exit 0" : detail) }
        // osascript prints a failed script's error as "execution error: <text> (<number>)" and exits 1.
        let number = ran.error.range(of: #"\((-?[0-9]+)\)\s*$"#, options: .regularExpression)
            .map { String(ran.error[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "() \n")) }.flatMap { Int($0) }
        switch number {
        case -128: return (.cancelled, detail)
        case 65: return (.targetGone, detail)
        case 66: return (.notVerified, detail)
        default: return (.failed, detail.isEmpty ? "exit \(ran.status)" : detail)
        }
    }

    /// The running instance and its start line, read as SkyCut's checks will compare it (NeuralEngineService).
    nonisolated static func findService() -> (NeuralEngineState.Instance, String)? {
        guard let instance = NeuralEngineService.scan(), let line = NeuralEngineService.startLine(of: instance) else { return nil }
        return (instance, line)
    }

    /// The real child: osascript with its output read, ended by `handle.end()`.
    nonisolated static func runChild(_ executable: String, _ arguments: [String], _ handle: ChildHandle) -> Ran {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        process.standardInput = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return Ran(status: -1, output: "", error: error.localizedDescription) }
        handle.attach { process.terminate() }
        ended.wait()
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let err = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Ran(status: process.terminationStatus, output: out, error: err)
    }
}

/// Ends the child once it runs (or as soon as it starts, when ended before).
final class ChildHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var stop: (() -> Void)?
    private var isEnded = false

    var ended: Bool { lock.withLock { isEnded } }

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
}
