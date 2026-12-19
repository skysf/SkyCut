import AppKit
import Foundation
@testable import SrtFlow

// The restart (plan 8.1) against a recorder in place of the script: never the real runner (private to the App's one restart), never a
// signal to anything but a process this check started, never a password dialog. How the script is called: RestartScriptChecks.

/// Stands in for the script: records the values it was called with and answers as told, once `dialog` opens (nil: at once).
final class RecorderRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    private var threads: [String] = []
    var answer = NeuralEngineRestart.Answer(done: true)
    var dialog: Gate?
    /// What running it did to the (fake) service.
    var onRun: @Sendable () -> Void = {}

    var recorded: [[String]] { lock.withLock { calls } }
    /// Where it was called: the thread's name, or that it was the main one.
    var calledOn: [String] { lock.withLock { threads } }

    var runner: NeuralEngineRestart.Runner {
        { [self] values in
            lock.withLock {
                calls.append(values)
                threads.append(Thread.isMainThread ? "the main thread" : Thread.current.name ?? "")
            }
            dialog?.pass()
            onRun()
            return answer
        }
    }
}

/// The person's click, on a restart whose runner is a recorder.
@MainActor func press(_ restart: NeuralEngineRestart) { NeuralEngineRestartButton.clickForChecks(restart) }

private let startLine = "Sat Dec 20 01:02:03 2025"

/// `service`: the instance running (nil: none).
@MainActor private func rig(_ recorder: RecorderRunner, service: InstanceBox) -> (NeuralEngineRestart, NeuralEngineMonitor, NeuralEngineLedger) {
    let ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: ledger.clock(), instance: service.value, cpuSeconds: nil) })
    monitor.slotsGone = { false }
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { service.value.map { ($0, startLine) } },
                                      stillThere: { service.value == $0 })
    return (restart, monitor, ledger)
}

private func running() -> InstanceBox {
    let service = InstanceBox()
    service.value = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    return service
}

@MainActor func runRestartChecks() async {
    group("restart: the values the script gets and what its answer says, against a recorder")
    let recorder = RecorderRunner(), service = running()
    recorder.onRun = { service.value = nil }
    let (restart, monitor, ledger) = rig(recorder, service: service)
    let waited = ledger.begin(.vision, instance: service.value)
    press(restart)
    checkEqual(monitor.report.restart, .inProgress, "from the click on: in progress")
    press(restart)
    check(await eventually(5) { monitor.report.restart != .inProgress }, "it ended")
    checkEqual(recorder.recorded.count, 1, "a second click while one runs does nothing")
    let values = recorder.recorded.first ?? []
    checkEqual(Array(values.prefix(2)), ["4242", startLine], "the script gets the pid and the start line")
    check(values.count == 3 && values[2].contains("SkyCut") && !values[2].contains("ANECompilerService"),
          "and SkyCut's own prompt, never the process name (\(values.last ?? ""))")
    checkEqual(monitor.report.restart, .stopped(checking: true), "it ended well and the instance is gone: stopped, checking")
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

    for (name, answer, expected) in answers {
        let (outcome, detail) = NeuralEngineRestart.outcome(answer)
        checkEqual(outcome, expected, "the script's end: \(name)")
        check(!detail.isEmpty && answer.number.map { detail.contains("(\($0))") } != false, "with a detail kept for get_status, and its number (\(detail))")
    }

    let staying = running()
    let (still, stillMonitor, stillLedger) = rig(RecorderRunner(), service: staying)
    press(still)
    check(await eventually(10) { stillMonitor.report.restart == .stillEnding }, "it ended well but the instance is still there after 5 s: still ending")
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
    checkEqual(none.recorded.count, 0, "and the script is never called: no dialog")
    checkEqual(nothingLedger.slotHolders, [old], "what waited on the instance that is gone is stale from the click on")

    await waitChecks()
    await phaseChecks()
    await unprovenChecks()
    runRestartScriptChecks()
}

private typealias Answer = NeuralEngineRestart.Answer
private func failed(_ number: Int?, _ text: String = "The command exited with a non-zero status.") -> Answer { .init(number: number, text: text) }

private let answers: [(String, Answer, NeuralEngineStatusReport.Restart)] = [
    ("the person cancelled macOS's dialog", failed(-128, "User canceled."), .cancelled),
    ("65", failed(65), .targetGone), ("66", failed(66), .notVerified), ("67", failed(67), .failed),
    // These don't say whether the stop was sent: by themselves, nothing is known.
    ("an error of macOS's own", failed(-60007, "The authorization was denied since no interaction with the user was allowed."), .cannotTell),
    ("an error without a number", failed(nil, "something else"), .cannotTell), ("an error that says nothing", failed(nil, ""), .cannotTell),
    ("it ended well", .init(done: true), .stopped(checking: true)),
]

/// The wait for the password is the person's: SkyCut sets it no end, and nothing of SkyCut's waits for it.
@MainActor private func waitChecks() async {
    group("restart: the dialog waits for the person, with no end of SkyCut's, and nothing waits for it: quitting least of all")
    let dialog = Gate(), up = RecorderRunner()
    up.dialog = dialog
    up.answer = failed(-128, "User canceled.")
    let (restart, monitor, _) = rig(up, service: running())
    press(restart)
    check(await eventually(5) { dialog.started == 1 }, "the dialog is up")
    checkEqual(up.calledOn, ["SrtFlow.NeuralEngine.restart"], "the script is called on a thread of its own")
    let start = ProcessInfo.processInfo.systemUptime
    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
    let took = ProcessInfo.processInfo.systemUptime - start
    check(took < 0.5, "SkyCut quitting is told and goes on at once (\(took) s)")
    try? await Task.sleep(for: .milliseconds(500))
    check(restart.isRunning && monitor.report.restart == .inProgress, "and it still waits for the person: nothing of SkyCut's ends it")
    dialog.open()
    check(await eventually(5) { monitor.report.restart == .cancelled && !restart.isRunning }, "until they cancel in macOS's dialog: cancelled")
    press(restart)
    check(await eventually(5) { up.recorded.count == 2 && !restart.isRunning }, "a later click starts afresh")

    // A process of this check with such a restart under way quits the way SkyCut does.
    let ready = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-quit-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ready) }
    let app = Process()
    app.executableURL = Bundle.main.executableURL
    app.arguments = [quitWhileWaitingArgument, ready.path]
    do { try app.run() } catch { check(false, "a process of this check started: \(error)") }
    var shell = pid_t(0)
    check(await eventually(30) { shell = pid_t((try? String(contentsOf: ready, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0; return shell > 1 },
          "a process of this check waits for a script of its own")
    let asked = ProcessInfo.processInfo.systemUptime
    let ended = await eventually(10) { !app.isRunning }
    let quit = ProcessInfo.processInfo.systemUptime - asked
    check(ended && app.terminationStatus == 0 && quit < 5, "and quits under it, without waiting for it (\(quit) s; the script takes 60 s)")
    if app.isRunning { app.terminate() }
    if shell > 1 { kill(shell, SIGTERM) }   // the script's own harmless `sleep`
}

/// «In progress» is said before any dialog can be up, and after it: so its words can't speak of one (CXNE5 finding 1).
@MainActor private func phaseChecks() async {
    group("restart: in progress from the click to the outcome, also with no dialog up")
    let looking = Gate(), service = running(), recorder = RecorderRunner()
    let ledger = NeuralEngineLedger(), monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
    monitor.slotsGone = { false }
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { looking.pass(); return service.value.map { ($0, startLine) } },
                                      stillThere: { service.value == $0 })
    press(restart)
    check(await eventually(5) { looking.started == 1 }, "the click looks the service up first")
    check(recorder.recorded.isEmpty && monitor.report.restart == .inProgress, "in progress, with no dialog asked for yet")
    looking.open()
    check(await eventually(5) { recorder.recorded.count == 1 }, "the script came back")
    try? await Task.sleep(for: .milliseconds(300))
    check(restart.isRunning && monitor.report.restart == .inProgress, "and still in progress while the stop has its few seconds")
    service.value = nil
    check(await eventually(5) { monitor.report.restart == .stopped(checking: false) }, "until the instance is gone")
}

let quitWhileWaitingArgument = "--quit-while-waiting"

/// The process above: a restart whose script is a harmless shell that takes a minute, as the real one may; once it runs, this quits.
@MainActor func quitWhileWaiting(_ ready: String) -> Never {
    let monitor = NeuralEngineMonitor(ledger: NeuralEngineLedger(), reader: { nil }), service = running()
    let script = """
        on \(NeuralEngineRestart.handler)(theFile)
        do shell script "echo $$ > " & quoted form of theFile & "; exec /bin/sleep 60"
        end \(NeuralEngineRestart.handler)
        """
    let restart = NeuralEngineRestart(monitor: monitor, runner: { _ in NeuralEngineRestart.callForChecks(script, [ready]) },
                                      find: { service.value.map { ($0, startLine) } }, stillThere: { service.value == $0 })
    press(restart)
    Task { @MainActor in
        while ((try? String(contentsOfFile: ready, encoding: .utf8)) ?? "").isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        precondition(restart.isRunning)
        NSApplication.shared.terminate(nil)
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    NSApplication.shared.run()
    exit(1)
}

/// What couldn't be looked up, or contradicts the script's answer, proves nothing: never stopped or gone.
@MainActor private func unprovenChecks() async {
    group("restart: an outcome says only what a look at the instance bears out")
    let instance = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    struct Lost: Error {}
    let well = Answer(done: true), cancelled = failed(-128, "User canceled."), other = failed(-2700, "something else")
    let cases: [(String, Answer, Bool?, NeuralEngineStatusReport.Restart)] = [
        ("it ended well, the instance gone", well, false, .stopped(checking: true)),
        ("it ended well, though the same instance still runs", well, true, .stillEnding),
        ("it ended well, and whether the instance still runs can't be looked up", well, nil, .cannotTell),
        ("cancelled, the same instance runs", cancelled, true, .cancelled),
        ("cancelled, the instance has ended by itself meanwhile", cancelled, false, .cancelled),
        ("cancelled, the instance can't be looked up", cancelled, nil, .cancelled),
        ("65, the instance gone", failed(65), false, .targetGone),
        ("65, though the same instance still runs", failed(65), true, .notVerified),
        ("65, the instance can't be looked up", failed(65), nil, .notVerified),
        ("66, the instance gone", failed(66), false, .notVerified),
        ("66, the same instance runs", failed(66), true, .notVerified),
        ("66, the instance can't be looked up", failed(66), nil, .notVerified),
        ("67, the instance gone", failed(67), false, .cannotTell),
        ("67, the same instance runs", failed(67), true, .failed),
        ("67, the instance can't be looked up: the script's own word that its kill failed", failed(67), nil, .failed),
        ("another error, the instance gone", other, false, .cannotTell),
        ("another error, the same instance runs on", other, true, .failed),
        ("another error, the instance can't be looked up", other, nil, .cannotTell),
        ("an error that says nothing, the instance can't be looked up", failed(nil, ""), nil, .cannotTell),
    ]
    var waits: [(String, NeuralEngineMonitor, NeuralEngineLedger, Bool?, NeuralEngineStatusReport.Restart, NeuralEngineRestart)] = []
    for (name, answer, there, expected) in cases {
        let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
        recorder.answer = answer
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
        monitor.slotsGone = { false }
        let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { (instance, startLine) }, stillThere: { _ in there })
        _ = ledger.begin(.vision, instance: instance)
        press(restart)
        waits.append((name, monitor, ledger, there, expected, restart))
    }
    for (name, monitor, ledger, there, expected, restart) in waits {
        check(await eventually(12) { !restart.isRunning }, "\(name): over")
        checkEqual(monitor.report.restart, expected, name)
        checkEqual(ledger.slotHolders.isEmpty, there != false, "\(name): what waited on it is stale only once it is known to be gone")
    }
    checkEqual(NeuralEngineStatusJSON.restartState(.cannotTell), "cannot_tell", "get_status says so")
    // An error that doesn't say whether the stop was sent, the instance still seen, and gone a moment later: it was on its way.
    let hidden = RecorderRunner(), looks = Gate(), landed = NeuralEngineMonitor(ledger: NeuralEngineLedger(), reader: { nil })
    hidden.answer = other
    looks.open()
    let landing = NeuralEngineRestart(monitor: landed, runner: hidden.runner, find: { (instance, startLine) },
                                      stillThere: { _ in looks.pass(); return looks.started == 1 })
    press(landing)
    check(await eventually(8) { !landing.isRunning }, "an error that may hide a stop: over")
    checkEqual(landed.report.restart, .cannotTell, "the stop that lands right after the first look isn't called a failure")

    let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
    let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { throw Lost() }, stillThere: { _ in nil })
    _ = ledger.begin(.vision, instance: instance)
    press(restart)
    check(await eventually(5) { monitor.report.restart == .notVerified }, "the click couldn't look the service up: not confirmed, never \"it had already ended\"")
    check(recorder.recorded.isEmpty && ledger.slotHolders.isEmpty, "nothing is run, and nothing taken for gone")

    // The scan at the click finds none, but the instance SkyCut knows still runs when it is asked for itself, or can't be asked for.
    for there in [true, nil] as [Bool?] {
        let recorder = RecorderRunner(), ledger = NeuralEngineLedger()
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
        let restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner, find: { nil }, stillThere: { _ in there })
        _ = ledger.begin(.vision, instance: instance)
        press(restart)
        let known = there == true ? "still runs" : "can't be looked up"
        check(await eventually(5) { !restart.isRunning }, "the scan finds none, the known instance \(known): over")
        checkEqual(monitor.report.restart, .notVerified, "the known instance \(known): never \"it had already ended\"")
        check(recorder.recorded.isEmpty && ledger.slotHolders.isEmpty, "the known instance \(known): nothing is run, and what waits on it isn't stale")
    }

    // Every click looks the service up again: what the earlier one found is never used twice.
    let twice = RecorderRunner(), service = running()
    twice.answer = cancelled
    let (again, _, _) = rig(twice, service: service)
    press(again)
    check(await eventually(5) { twice.recorded.count == 1 && !again.isRunning }, "a first click")
    service.value = NeuralEngineState.Instance(pid: 4300, started: 1_766_000_900)
    press(again)
    check(await eventually(5) { twice.recorded.count == 2 && !again.isRunning }, "a second one")
    checkEqual(twice.recorded.compactMap(\.first), ["4242", "4300"], "each stops only what its own look found")
}
