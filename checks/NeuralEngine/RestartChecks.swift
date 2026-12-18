import Foundation
@testable import SrtFlow

// The restart (plan 8.1) against a recorder in place of osascript: never the real runner, never a signal to anything. The
// root script itself runs as the user only against this check's own process, a pid that doesn't exist and launchd, where it
// must fail closed before its kill (uid, start line, executable).

/// Stands in for osascript: records what it was asked to run and answers as told; it can wait until the restart ends it.
final class RecorderRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, [String])] = []
    var answer = NeuralEngineRestart.Ran(status: 0, output: "", error: "")
    var waitsForEnd = false

    var recorded: [(String, [String])] { lock.withLock { calls } }

    var runner: NeuralEngineRestart.Runner {
        { [self] executable, arguments, handle in
            lock.withLock { calls.append((executable, arguments)) }
            if waitsForEnd {
                let ended = DispatchSemaphore(value: 0)
                handle.attach { ended.signal() }
                ended.wait()
                return .init(status: 15, output: "", error: "")
            }
            return answer
        }
    }
}

@MainActor private func rig(_ recorder: RecorderRunner, found: Bool = true, stays: Bool = false)
    -> (NeuralEngineRestart, NeuralEngineMonitor, NeuralEngineLedger) {
    let ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: 0, instance: nil, cpuSeconds: nil) })
    monitor.slotsGone = { false }
    let instance = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner,
                                      find: { found ? (instance, "Sat Dec 20 01:02:03 2025") : nil }, stillThere: { _ in stays })
    return (restart, monitor, ledger)
}

@MainActor func runRestartChecks() async {
    group("restart: the exact script, its arguments and every outcome, against a recorder")
    let recorder = RecorderRunner()
    let (restart, monitor, ledger) = rig(recorder)
    restart.begin()
    checkEqual(monitor.report.restart, .waitingForPassword, "while it runs: waiting for the password")
    restart.begin()
    check(await eventually(5) { monitor.report.restart != .waitingForPassword }, "it ended")
    checkEqual(recorder.recorded.count, 1, "a second click while one runs does nothing")
    if let (executable, arguments) = recorder.recorded.first {
        checkEqual(executable, "/usr/bin/osascript", "a child osascript")
        checkEqual(Array(arguments.suffix(3).prefix(2)), ["4242", "Sat Dec 20 01:02:03 2025"], "with the pid and the start line as arguments")
        check(arguments.last?.contains("SkyCut") == true && arguments.last?.contains("ANECompilerService") == false,
              "and SkyCut's own prompt, never the process name (\(arguments.last ?? ""))")
        let script = arguments.enumerated().filter { $0.offset % 2 == 1 && $0.offset < 6 }.map(\.element)
        checkEqual(script.first, "on run argv", "on run argv")
        checkEqual(script.last, "end run", "end run")
        let line = script.count == 3 ? script[1] : ""
        for part in ["do shell script \"/bin/sh -c \" & quoted form of \"", "& \" sh \" & quoted form of (item 1 of argv)",
                     "quoted form of (item 2 of argv)", "with prompt (item 3 of argv) with administrator privileges"] {
            check(line.contains(part), "the AppleScript line has \(part)")
        }
    }
    let root = NeuralEngineRestart.rootScript
    for part in ["/bin/ps -o uid=", "/bin/ps -o lstart=", "/usr/sbin/lsof -a -p \"$pid\" -d txt -Fn", "|| exit 65", "|| exit 66",
                 "/bin/kill -9 \"$pid\" || exit 67", "'\(NeuralEngineService.path)'", "export LC_ALL=C TZ=UTC"] {
        check(root.contains(part), "the root script has \(part)")
    }
    let commands = root.components(separatedBy: CharacterSet(charactersIn: ";|$(")).map { $0.trimmingCharacters(in: .whitespaces) }
    for bare in ["ps ", "kill ", "lsof ", "sed ", "tr ", "head "] {
        check(!commands.contains { $0.hasPrefix(bare) }, "every command in the root script has an absolute path (no bare \(bare))")
    }
    checkEqual(monitor.report.restart, .stopped(checking: true), "exit 0 and the instance gone: stopped, checking")
    ledger.end(ledger.begin(.vision, instance: nil), succeeded: true)
    monitor.refresh()
    checkEqual(monitor.report.restart, .stopped(checking: false), "SkyCut's next success after it ends the checking")

    let cases: [(NeuralEngineRestart.Ran, NeuralEngineStatusReport.Restart)] = [
        (.init(status: 1, output: "", error: "execution error: User canceled. (-128)\n"), .cancelled),
        (.init(status: 1, output: "", error: "execution error: The command exited with a non-zero status. (65)\n"), .targetGone),
        (.init(status: 1, output: "", error: "execution error: The command exited with a non-zero status. (66)\n"), .notVerified),
        (.init(status: 1, output: "", error: "execution error: The command exited with a non-zero status. (67)\n"), .failed),
        (.init(status: 1, output: "", error: "something else"), .failed),
    ]
    for (ran, expected) in cases {
        checkEqual(NeuralEngineRestart.outcome(ran, ended: false).0, expected, "osascript's \(ran.error.trimmingCharacters(in: .newlines))")
        check(!NeuralEngineRestart.outcome(ran, ended: false).1.isEmpty, "with its detail kept for get_status")
    }
    checkEqual(NeuralEngineRestart.outcome(.init(status: 0, output: "", error: ""), ended: false).0, .stopped(checking: true), "exit 0")
    checkEqual(NeuralEngineRestart.outcome(.init(status: 15, output: "", error: ""), ended: true).0, .cancelled, "ended by SkyCut")

    let staying = RecorderRunner()
    let (still, stillMonitor, _) = rig(staying, stays: true)
    still.begin()
    check(await eventually(10) { stillMonitor.report.restart == .stillEnding }, "exit 0 but the instance still there after 5 s: still ending")

    let none = RecorderRunner()
    let (gone, goneMonitor, _) = rig(none, found: false)
    gone.begin()
    check(await eventually(5) { goneMonitor.report.restart == .targetGone }, "no service running: nothing to stop")
    checkEqual(none.recorded.count, 0, "and osascript is never run")

    group("restart: SkyCut's Cancel, quitting and the 10-minute end each end the wait")
    for (name, end) in [("Cancel", { (restart: NeuralEngineRestart) in restart.cancel() }),
                        ("quitting", { (restart: NeuralEngineRestart) in restart.appWillQuit() })] {
        let waiting = RecorderRunner()
        waiting.waitsForEnd = true
        let (running, runningMonitor, _) = rig(waiting)
        running.begin()
        check(await eventually(5) { waiting.recorded.count == 1 }, "\(name): the dialog is up")
        end(running)
        check(await eventually(5) { runningMonitor.report.restart == .cancelled }, "\(name) ends it: cancelled, nothing stopped")
        check(!running.isRunning, "\(name): no child left")
    }
    let slow = RecorderRunner()
    slow.waitsForEnd = true
    let (timed, timedMonitor, _) = rig(slow)
    timed.maximum = .milliseconds(300)
    timed.begin()
    check(await eventually(5) { timedMonitor.report.restart == .cancelled }, "after its maximum the wait ends by itself")

    group("restart: the root script fails closed as the user (never reaching its kill)")
    let own = runRoot(String(getpid()), NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", String(getpid())])?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    checkEqual(own, 65, "this check's own process is not root: 65, nothing signalled")
    checkEqual(runRoot("999999", "Sat Dec 20 01:02:03 2025"), 65, "a pid that doesn't exist: 65")
    checkEqual(runRoot("12abc", "x"), 65, "a pid that isn't a number: 65")
    let launchd = NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", "1"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    checkEqual(runRoot("1", launchd + " "), 65, "root's launchd with another start line: 65")
    checkEqual(runRoot("1", launchd), 66, "root's launchd with its own start line: its executable isn't the service's, 66")
}

/// Runs the root script as this user with `sh -c` (the arguments as osascript passes them) and returns its exit status.
private func runRoot(_ pid: String, _ start: String) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", NeuralEngineRestart.rootScript, "sh", pid, start]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return -1 }
    process.waitUntilExit()
    return process.terminationStatus
}
