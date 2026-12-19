import AppKit
import Foundation
@testable import SrtFlow

// The restart (plan 8.1) against a recorder in place of osascript: never the real runner (private to the App's one restart),
// never a signal to anything but a child this check started (ChildChecks). The root script itself runs as the user only against
// this check's own process, a pid that doesn't exist, text that is no pid, and launchd, where it must fail closed before its
// kill (uid, start line, executable); even past its checks its kill would be the user's, refused by macOS for launchd.

/// Stands in for osascript: records what it was asked to run and answers as told; it can wait until the restart ends it, or its
/// time is up.
final class RecorderRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, [String])] = []
    var answer = NeuralEngineRestart.Ran(status: 0)
    var waitsForEnd = false
    /// What running it did to the (fake) service.
    var onRun: @Sendable () -> Void = {}

    var recorded: [(String, [String])] { lock.withLock { calls } }

    var runner: NeuralEngineRestart.Runner {
        { [self] executable, arguments, seconds, handle in
            lock.withLock { calls.append((executable, arguments)) }
            onRun()
            if waitsForEnd {
                handle.wait(seconds)
                return .init(status: 15, finished: false)
            }
            return answer
        }
    }
}

/// The person's click, on a restart whose runner is a recorder.
@MainActor func press(_ restart: NeuralEngineRestart) { NeuralEngineRestartButton.clickForChecks(restart) }

/// `service`: the instance running (nil: none); `scriptRuns`: whether a root script of this restart is still seen running.
@MainActor private func rig(_ recorder: RecorderRunner, service: InstanceBox, scriptRuns: @escaping @Sendable () -> Bool? = { false })
    -> (NeuralEngineRestart, NeuralEngineMonitor, NeuralEngineLedger) {
    let ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: ledger.clock(), instance: service.value, cpuSeconds: nil) })
    monitor.slotsGone = { false }
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner,
                                      find: { service.value.map { ($0, "Sat Dec 20 01:02:03 2025") } }, stillThere: { service.value == $0 },
                                      scriptRuns: { _ in scriptRuns() })
    return (restart, monitor, ledger)
}

/// A restart whose child is one of this check's own.
@MainActor private func rig(service: InstanceBox, _ runner: @escaping NeuralEngineRestart.Runner) -> (NeuralEngineRestart, NeuralEngineMonitor, NeuralEngineLedger) {
    let ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: ledger.clock(), instance: service.value, cpuSeconds: nil) })
    monitor.slotsGone = { false }
    let restart = NeuralEngineRestart(monitor: monitor, runner: runner, find: { service.value.map { ($0, "Sat Dec 20 01:02:03 2025") } },
                                      stillThere: { service.value == $0 }, scriptRuns: { _ in false })
    return (restart, monitor, ledger)
}

private func running() -> InstanceBox {
    let service = InstanceBox()
    service.value = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    return service
}

@MainActor func runRestartChecks() async {
    group("restart: the exact script, its arguments and every outcome, against a recorder")
    let recorder = RecorderRunner(), service = running()
    recorder.onRun = { service.value = nil }
    let (restart, monitor, ledger) = rig(recorder, service: service)
    let waited = ledger.begin(.vision, instance: service.value)
    press(restart)
    checkEqual(monitor.report.restart, .waitingForPassword, "while it runs: waiting for the password")
    press(restart)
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
        check(line.contains(NeuralEngineRestart.scriptMark), "and the mark a running script is found by, unchanged by its quoting")
    }
    rootScriptText()
    // Compiled, never run: a mistake in its quoting would make every restart fail.
    let compiled = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-\(UUID().uuidString).scpt")
    defer { try? FileManager.default.removeItem(at: compiled) }
    let compile = NeuralEngineChild.run("/usr/bin/osacompile", ["-o", compiled.path] + NeuralEngineRestart.appleScript.flatMap { ["-e", $0] }, deadline: 60)
    check(compile.finished && compile.status == 0, "the AppleScript compiles (\(compile.status) \(compile.error))")
    checkEqual(monitor.report.restart, .stopped(checking: true), "exit 0 and the instance gone: stopped, checking")
    ledger.end(ledger.begin(.vision, instance: nil), succeeded: true)
    monitor.refresh()
    checkEqual(monitor.report.restart, .stopped(checking: false), "SkyCut's next success after it ends the checking")
    ledger.end(waited, succeeded: false)
    let idle = running(), quiet = RecorderRunner()
    quiet.onRun = { idle.value = nil }
    let (unneeded, unneededMonitor, _) = rig(quiet, service: idle)
    press(unneeded)
    check(await eventually(5) { unneededMonitor.report.restart == .stopped(checking: false) }, "a restart nobody waited for is just stopped: nothing to check")
    checkEqual(NeuralEngineWords.skyCut(unneededMonitor.report, locale: Locale(identifier: "en")), "Working normally", "and SkyCut's line stays what it was")

    func failed(_ number: String) -> NeuralEngineRestart.Ran {
        .init(status: 1, error: "execution error: The command exited with a non-zero status. (\(number))\n")
    }
    let cases: [(String, NeuralEngineRestart.Ran, Bool, NeuralEngineStatusReport.Restart)] = [
        ("cancelled in macOS's dialog", .init(status: 1, error: "execution error: User canceled. (-128)\n"), false, .cancelled),
        ("65", failed("65"), false, .targetGone), ("66", failed("66"), false, .notVerified), ("67", failed("67"), false, .failed),
        ("anything else", .init(status: 1, error: "something else"), false, .failed),
        ("exit 0", .init(status: 0), false, .stopped(checking: true)),
        ("exit 0 just as SkyCut ended it", .init(status: 0), true, .stopped(checking: true)),
        ("65 just as SkyCut ended it", failed("65"), true, .targetGone),
        ("ended by SkyCut with no answer", .init(status: 15, finished: false), true, .cannotTell),
        ("ended by SkyCut, caught and exited", .init(status: 1, error: "terminated"), true, .cannotTell),
        ("ended by something else's signal", .init(status: 9, finished: false), false, .cannotTell),
    ]
    for (name, ran, ended, expected) in cases {
        let (outcome, detail) = NeuralEngineRestart.outcome(ran, ended: ended)
        checkEqual(outcome, expected, "osascript's end: \(name)")
        check(!detail.isEmpty, "with a detail kept for get_status")
    }

    let staying = running()
    let (still, stillMonitor, stillLedger) = rig(RecorderRunner(), service: staying)
    press(still)
    check(await eventually(10) { stillMonitor.report.restart == .stillEnding }, "exit 0 but the instance still there after 5 s: still ending")
    let waiting = stillLedger.begin(.vision, instance: staying.value)
    staying.value = nil
    stillLedger.record(.init(at: stillLedger.clock(), instance: nil, cpuSeconds: nil))
    check(await eventually { stillMonitor.report.restart == .stopped(checking: true) }, "once a reading no longer finds it: stopped, checking")
    checkEqual(stillLedger.slotHolders, [waiting], "and what waited on it is stale")

    let none = RecorderRunner(), gone = InstanceBox()
    gone.value = nil
    let (nothing, nothingMonitor, nothingLedger) = rig(none, service: gone)
    let old = nothingLedger.begin(.vision, instance: NeuralEngineState.Instance(pid: 4000, started: 1))
    press(nothing)
    check(await eventually(5) { nothingMonitor.report.restart == .targetGone }, "no service running: nothing to stop")
    checkEqual(none.recorded.count, 0, "and osascript is never run")
    checkEqual(nothingLedger.slotHolders, [old], "what waited on the instance that is gone is stale from the click on")

    await cancelChecks()

    group("restart: the root script fails closed as the user (never reaching its kill)")
    check(getuid() != 0, "these run as the user, never as root")
    let own = runRoot(String(getpid()), NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", String(getpid())])?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    checkEqual(own, 65, "this check's own process is not root: 65, nothing signalled")
    checkEqual(runRoot("999999", "Sat Dec 20 01:02:03 2025"), 65, "a pid that doesn't exist: 65")
    checkEqual(runRoot("12abc", "x"), 65, "a pid that isn't a number: 65")
    let launchd = NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", "1"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    checkEqual(runRoot("1", launchd + " "), 65, "root's launchd with another start line: 65")
    checkEqual(runRoot("1", launchd), 66, "root's launchd with its own start line: its executable isn't the service's, 66")
}

/// Cancel, quitting and the ten-minute end: the child is ended, and the outcome says only what is proven.
@MainActor private func cancelChecks() async {
    group("restart: SkyCut's Cancel, quitting and the 10-minute end each end the wait; cancelled only when nothing can have been stopped")
    let ends: [(String, @MainActor (NeuralEngineRestart) -> Void)] = [
        ("Cancel", { $0.cancel() }),
        ("quitting", { _ in NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil) }),
    ]
    for (name, end) in ends {
        let waiting = RecorderRunner()
        waiting.waitsForEnd = true
        let (restart, monitor, _) = rig(waiting, service: running())
        press(restart)
        check(await eventually(5) { waiting.recorded.count == 1 }, "\(name): the dialog is up")
        end(restart)
        check(await eventually(2) { monitor.report.restart == .cancelled }, "\(name) ends it: the same instance runs and no root script does, so cancelled")
        check(!restart.isRunning, "\(name): no child left")
    }
    let slow = RecorderRunner()
    slow.waitsForEnd = true
    let (timed, timedMonitor, _) = rig(slow, service: running())
    timed.maximum = 0.3
    press(timed)
    check(await eventually(5) { timedMonitor.report.restart == .cancelled }, "after its maximum the wait ends by itself")

    await childChecks()
    await unprovenChecks()

    // The person had already typed the password: the root script went on after its osascript was ended, and the service is gone.
    let approved = RecorderRunner(), service = running()
    approved.waitsForEnd = true
    let (late, lateMonitor, lateLedger) = rig(approved, service: service)
    let old = lateLedger.begin(.vision, instance: service.value)
    press(late)
    check(await eventually(5) { approved.recorded.count == 1 }, "the dialog is up")
    service.value = nil
    late.cancel()
    check(await eventually(5) { lateMonitor.report.restart == .cannotTell }, "the instance is gone after Cancel: SkyCut can't tell whether it stopped it")
    checkEqual(NeuralEngineStatusJSON.restartState(lateMonitor.report.restart), "cannot_tell", "get_status says so")
    checkEqual(lateLedger.slotHolders, [old], "and what waited on it is stale either way")

    // Its root script still runs when the child is gone: it may stop the service any moment.
    let slowScript = RecorderRunner(), same = running(), script = Flag()
    slowScript.waitsForEnd = true
    let (underway, underwayMonitor, _) = rig(slowScript, service: same, scriptRuns: { !script.isSet })
    press(underway)
    check(await eventually(5) { slowScript.recorded.count == 1 }, "the dialog is up")
    underway.cancel()
    try? await Task.sleep(for: .milliseconds(500))
    checkEqual(underwayMonitor.report.restart, .waitingForPassword, "while its root script runs, nothing is said yet")
    script.set()
    check(await eventually(2) { underwayMonitor.report.restart == .cancelled }, "it ended and the same instance still runs: cancelled")
    let unknown = RecorderRunner()
    unknown.waitsForEnd = true
    let (blind, blindMonitor, _) = rig(unknown, service: running(), scriptRuns: { nil })
    press(blind)
    check(await eventually(5) { unknown.recorded.count == 1 }, "the dialog is up")
    blind.cancel()
    check(await eventually(8) { blindMonitor.report.restart == .cannotTell }, "the processes can't be listed: SkyCut can't tell, within 5 s")

    // Finding a root script by every process's arguments: a harmless shell of this user with the same arguments. A list that has
    // a process without its arguments (one was just starting or ending) is no answer, so it is asked again, as the restart does.
    func runs(_ line: String) async -> Bool? {
        var found: Bool?
        _ = await eventually(10) { found = NeuralEngineRestart.rootScriptRuns(line); return found != nil }
        return found
    }
    let line = "Sat Dec 20 01:02:0\(Int.random(in: 0 ... 9)) 2025 \(UUID().uuidString)"
    checkEqual(await runs(line), false, "no process has this restart's script and start line")
    let shell = Process()
    shell.executableURL = URL(fileURLWithPath: "/bin/sh")
    shell.arguments = ["-c", "read line", "sh", NeuralEngineRestart.rootScript, line]
    shell.standardInput = Pipe()   // nothing ever comes: it waits without a child of its own
    do { try shell.run() } catch { check(false, "could not start a harmless shell: \(error)") }
    checkEqual(await runs(line), true, "one with them is found (ps shows every process's arguments)")
    shell.terminate()
    shell.waitUntilExit()
    let one = "S    /bin/sh -c … \(NeuralEngineRestart.scriptMark) … sh 4242 \(line)\n", others = "Ss   /sbin/launchd\nR    /bin/ps -axww\n"
    checkEqual(NeuralEngineRestart.scriptRuns(in: others, line), false, "a whole list without it")
    checkEqual(NeuralEngineRestart.scriptRuns(in: others + one, line), true, "one with it")
    checkEqual(NeuralEngineRestart.scriptRuns(in: others + "R    (sh)\n", line), nil, "a shell listed without its arguments may be it: no answer")
    checkEqual(NeuralEngineRestart.scriptRuns(in: others + "Z    <defunct>\nZ    (sh)\n", line), false, "the dead run nothing")
    checkEqual(NeuralEngineRestart.scriptRuns(in: "", line), nil, "a list of nothing is none")
}

/// What couldn't be looked up, or contradicts the script's answer, proves nothing: never stopped, cancelled or gone.
@MainActor private func unprovenChecks() async {
    group("restart: an outcome says only what a look at the instance and the processes bears out")
    let instance = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    struct Lost: Error {}
    func failed(_ number: Int) -> NeuralEngineRestart.Ran { .init(status: 1, error: "execution error: The command failed. (\(number))\n") }
    let silent = NeuralEngineRestart.Ran(status: 9, finished: false)
    let cases: [(String, NeuralEngineRestart.Ran, Bool?, Bool?, NeuralEngineStatusReport.Restart)] = [
        ("exit 0, and whether the instance still runs can't be looked up", .init(status: 0), nil, false, .cannotTell),
        ("exit 0, the instance gone", .init(status: 0), false, nil, .stopped(checking: true)),
        ("no answer, no script left, the instance can't be looked up", silent, nil, false, .cannotTell),
        ("no answer, the processes can't all be listed", silent, true, nil, .cannotTell),
        ("no answer, no script left, the same instance runs", silent, true, false, .failed),
        ("65, the instance gone", failed(65), false, false, .targetGone),
        ("65, though the same instance still runs", failed(65), true, false, .notVerified),
        ("65, the instance can't be looked up", failed(65), nil, false, .notVerified),
        ("67, the same instance runs", failed(67), true, false, .failed),
        ("67, the instance gone", failed(67), false, false, .cannotTell),
    ]
    var waits: [(String, NeuralEngineMonitor, NeuralEngineLedger, Bool?, NeuralEngineStatusReport.Restart, NeuralEngineRestart)] = []
    for (name, ran, there, script, expected) in cases {
        let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
        recorder.answer = ran
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
        monitor.slotsGone = { false }
        let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { (instance, "Sat Dec 20 01:02:03 2025") },
                                          stillThere: { _ in there }, scriptRuns: { _ in script })
        _ = ledger.begin(.vision, instance: instance)
        press(restart)
        waits.append((name, monitor, ledger, there, expected, restart))
    }
    for (name, monitor, ledger, there, expected, restart) in waits {
        check(await eventually(12) { !restart.isRunning }, "\(name): over")
        checkEqual(monitor.report.restart, expected, name)
        checkEqual(ledger.slotHolders.isEmpty, there != false, "\(name): what waited on it is stale only once it is known to be gone")
    }
    // No answer and no script left; the instance is still seen, and gone a moment later: a stop was on its way after all.
    let sent = RecorderRunner(), sentLedger = NeuralEngineLedger(), looks = Gate()
    sent.answer = silent
    looks.open()
    let sentMonitor = NeuralEngineMonitor(ledger: sentLedger, reader: { nil })
    let landing = NeuralEngineRestart(monitor: sentMonitor, runner: sent.runner, find: { (instance, "Sat Dec 20 01:02:03 2025") },
                                      stillThere: { _ in looks.pass(); return looks.started == 1 }, scriptRuns: { _ in false })
    press(landing)
    check(await eventually(5) { !landing.isRunning }, "a stop that lands right after the look")
    checkEqual(sentMonitor.report.restart, .cannotTell, "isn't called cancelled or failed")

    let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { throw Lost() }, stillThere: { _ in nil }, scriptRuns: { _ in nil })
    _ = ledger.begin(.vision, instance: instance)
    press(restart)
    check(await eventually(5) { monitor.report.restart == .notVerified }, "the click couldn't look the service up: not confirmed, never \"it had already ended\"")
    check(recorder.recorded.isEmpty && ledger.slotHolders.isEmpty, "nothing is run, and nothing taken for gone")

    // The scan at the click finds none, but the instance SkyCut knows still runs when it is asked for itself, or can't be asked for.
    for there in [true, nil] as [Bool?] {
        let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
        let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { nil }, stillThere: { _ in there }, scriptRuns: { _ in nil })
        _ = ledger.begin(.vision, instance: instance)
        press(restart)
        let known = there == true ? "still runs" : "can't be looked up"
        check(await eventually(5) { !restart.isRunning }, "the scan finds none, the known instance \(known): over")
        checkEqual(monitor.report.restart, .notVerified, "the known instance \(known): never \"it had already ended\"")
        check(recorder.recorded.isEmpty && ledger.slotHolders.isEmpty, "the known instance \(known): nothing is run, and what waits on it isn't stale")
    }
}

/// A shell that ignores SIGTERM, writes its pid to `ready` and waits 30 s.
private func harmless(_ ready: URL) -> [String] { ["-c", "trap '' TERM; echo $$ > \"$1\"; exec sleep 30", "sh", ready.path] }

/// This thread does nothing else for `seconds` (the main one, when the main actor calls it).
private func stall(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

/// The restart's child with a real child of this check in its place (a shell that ignores SIGTERM): it ends by its own clock, and
/// quitting leaves nothing of it behind, whatever the main thread or the restart's own queue is doing.
@MainActor private func childChecks() async {
    func pid(_ ready: URL) async -> pid_t? {
        guard await eventually(10, { (try? String(contentsOf: ready, encoding: .utf8))?.hasSuffix("\n") == true }) else { return nil }
        return (try? String(contentsOf: ready, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    func gone(_ pid: pid_t) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-child-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let late = folder.appendingPathComponent("late"), service = running()
    let (timed, timedMonitor, _) = rig(service: service) { _, _, seconds, handle in
        NeuralEngineChild.run("/bin/sh", harmless(late), deadline: seconds, handle: handle)
    }
    timed.maximum = 3   // enough for a slow Mac to start the shell
    press(timed)
    if let child = await pid(late) {
        stall(timed.maximum + 2 * NeuralEngineChild.grace + 1)   // the main thread is stuck meanwhile
        check(gone(child), "past its maximum the child ends by its own clock, with the main thread stuck all the while")
    } else { check(false, "the restart's child (a shell of this check) started") }
    check(await eventually(8) { timedMonitor.report.restart == .cancelled }, "and the restart then says it was cancelled")

    let up = folder.appendingPathComponent("up")
    let (quitting, quittingMonitor, _) = rig(service: service) { _, _, seconds, handle in
        NeuralEngineChild.run("/bin/sh", harmless(up), deadline: seconds, handle: handle)
    }
    press(quitting)
    if let child = await pid(up) {
        let start = ProcessInfo.processInfo.systemUptime
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        let took = ProcessInfo.processInfo.systemUptime - start
        check(gone(child), "quitting: by the time SkyCut goes on, the child is gone, though it ignores SIGTERM")
        check(took < 2 * NeuralEngineChild.grace + 1, "within 2 s (\(took) s)")
    } else { check(false, "another one started") }
    check(await eventually(8) { quittingMonitor.report.restart == .cancelled }, "cancelled")

    // The restart's queue comes late (a busy Mac): quitting was already under way when it would have started the child.
    final class Seen: @unchecked Sendable { var ran: NeuralEngineRestart.Ran?; var asked = false }
    let seen = Seen(), never = folder.appendingPathComponent("never")
    let (slow, slowMonitor, _) = rig(service: service) { _, _, seconds, handle in
        seen.asked = true
        stall(3)
        seen.ran = NeuralEngineChild.run("/bin/sh", harmless(never), deadline: seconds, handle: handle)
        return seen.ran ?? .init(status: -1)
    }
    press(slow)
    check(await eventually(5) { seen.asked }, "a restart whose child hasn't started yet")
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
    check(await eventually(10) { seen.ran != nil }, "its queue gets to the child after quitting went on")
    check(seen.ran?.status == -1 && !FileManager.default.fileExists(atPath: never.path), "and starts nothing (\(String(describing: seen.ran)))")
    check(await eventually(8) { slowMonitor.report.restart == .cancelled }, "cancelled")
}

/// The root script's text: every check before the kill, the start line right before it, absolute paths only.
private func rootScriptText() {
    let root = NeuralEngineRestart.rootScript
    for part in ["/bin/ps -o uid=", "/bin/ps -o lstart=", "/usr/sbin/lsof -a -p \"$pid\" -d txt -Fn", "|| exit 65", "|| exit 66",
                 "'\(NeuralEngineService.path)'", "export LC_ALL=C TZ=UTC", NeuralEngineRestart.scriptMark] {
        check(root.contains(part), "the root script has \(part)")
    }
    check(root.hasSuffix("[ \"$exe\" = '\(NeuralEngineService.path)' ] || exit 66; same || exit 65; /bin/kill -9 \"$pid\" || exit 67"),
          "its last step before the kill is the start line again, in the same shell")
    let commands = root.components(separatedBy: CharacterSet(charactersIn: ";|$(")).map { $0.trimmingCharacters(in: .whitespaces) }
    for bare in ["ps ", "kill ", "lsof ", "sed ", "tr ", "head "] {
        check(!commands.contains { $0.hasPrefix(bare) }, "every command in the root script has an absolute path (no bare \(bare))")
    }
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
