import Foundation
@testable import SrtFlow

// After a replacement or the person's restart (docs/architecture/neural-engine.md section 2, items 3 and 6): an attempt of the
// old instance never keeps its kind off while a slot is free, also one begun with none running and first bound to that
// instance, and also while no new instance runs yet; only a fresh attempt proves that SkyCut works again. The ledger is the one
// source of an attempt's instance: NeuralWork, the monitor and the restart all ask it.

private typealias Instance = NeuralEngineState.Instance
private let first = Instance(pid: 4242, started: 1_766_000_000)
private let second = Instance(pid: 4300, started: 1_766_000_900)

/// NeuralWork, the monitor and the restart on one ledger, a hand-moved clock and a service whose instance the check sets.
@MainActor private final class RecoveryRig {
    let clock = ManualClock()
    let timers: ManualTimers
    let ledger: NeuralEngineLedger
    let service = InstanceBox()
    let work: NeuralWork
    let monitor: NeuralEngineMonitor
    let recorder = RecorderRunner()
    let restart: NeuralEngineRestart

    init(stopTakesEffect: Bool = true) {
        timers = ManualTimers(clock: clock)
        ledger = NeuralEngineLedger(clock: clock.reading)
        service.value = first
        let service = service, clock = clock, recorder = recorder
        work = NeuralWork(ledger: ledger, look: { .init(instance: service.value, at: clock.now) }, schedule: timers.schedule)
        monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: clock.now, instance: service.value, cpuSeconds: service.value == nil ? nil : clock.now) })
        monitor.readingInterval = .seconds(3_600)   // only the readings fed below (and its first one) count
        let work = work
        monitor.slotsGone = { work.noSlotLeft }
        recorder.onRun = { if stopTakesEffect { service.value = nil } }
        restart = NeuralEngineRestart(monitor: monitor, runner: recorder.runner,
                                      find: { service.value.map { ($0, "Sat Dec 20 01:02:03 2025") } }, stillThere: { service.value == $0 },
                                      scriptRuns: { _ in false })
    }

    func start<T: Sendable>(_ kind: NeuralEngineState.Kind, within: Double = 50, _ body: @escaping @Sendable () throws -> T) -> Outcome<T> {
        let outcome = Outcome<T>(), work = work
        Task.detached { outcome.set(await work.run(kind, within: within, body)) }
        return outcome
    }

    /// A second later this is what runs, and a reading finds it. The monitor's own first reading, of what ran before, may arrive
    /// after it: it is older, and changes nothing.
    func finds(_ instance: Instance?) {
        clock.advance(1)
        service.value = instance
        ledger.record(.init(at: clock.now, instance: instance, cpuSeconds: instance == nil ? nil : clock.now))
    }
}

private func succeeded<T: Equatable>(_ outcome: Outcome<T>, _ value: T) -> Bool {
    if case .success(let found)? = outcome.result { return found == value }
    return false
}

@MainActor func runRecoveryChecks() async {
    group("recovery: an attempt begun with none running and first bound to a since-replaced instance blocks nothing")
    do {
        let rig = RecoveryRig()
        rig.service.value = nil   // nothing running when it starts (the service comes on demand)
        let gate = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "a Vision attempt started with no service running")
        rig.finds(first)          // the first instance seen: the attempt is its
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "answered at its 15 s deadline; it never returns")
        let held = rig.start(.vision) { 2 }
        check(await eventually { held.result != nil }, "while that instance runs, the next Vision call answers at once")
        checkEqual(held.result.map { if case .failure(.waiting) = $0 { true } else { false } }, true, "as waiting")
        rig.finds(second)         // replaced
        rig.ledger.record(.init(at: rig.clock.now - 0.5, instance: first, cpuSeconds: 900))   // read just before, recorded just after
        let fresh = rig.start(.vision) { 3 }
        check(await eventually { fresh.result != nil }, "after the replacement the next Vision call answers")
        check(succeeded(fresh, 3), "by running: the old attempt only holds its slot (\(String(describing: fresh.result)))")
        check(!rig.work.noSlotLeft, "one slot is still free, so no advice to reopen SkyCut")

        // The second slot goes the same way: both held by attempts of replaced instances.
        rig.service.value = nil
        let other = Gate()
        let hungToo = rig.start(.vision) { other.pass(); return 4 }
        check(await eventually { other.started == 1 }, "a second attempt started with none running")
        rig.finds(Instance(pid: 4400, started: 1_766_001_800))
        rig.timers.advance(15.1)
        check(await eventually { hungToo.result != nil }, "answered at its deadline")
        rig.finds(Instance(pid: 4500, started: 1_766_002_700))
        check(rig.work.noSlotLeft, "both Vision slots held by attempts of replaced instances: reopening SkyCut is the way back")
        gate.open()
        other.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }

    group("recovery: the service ends by itself or by someone else's hand, and none starts: its attempts don't keep their kind off")
    do {
        let rig = RecoveryRig()
        let gate = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "a Vision attempt on the running service")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "late; it never returns")
        rig.finds(nil)            // nothing runs any more, and nothing wakes the service but SkyCut's own work
        let next = rig.start(.vision) { 2 }
        check(await eventually { next.result != nil }, "the next Vision call answers")
        check(succeeded(next, 2), "by running beside it (\(String(describing: next.result)))")
        check(await eventually { rig.monitor.refresh(); return rig.monitor.report.state == .normal }, "its success is the proof that Vision works")

        let other = Gate()
        _ = rig.start(.vision) { other.pass(); return 3 }
        check(await eventually { other.started == 1 }, "another one hangs")
        rig.timers.advance(15.1)
        rig.finds(nil)
        check(!rig.work.noSlotLeft, "both slots held with no service to restart: for now they may just be slow")
        rig.timers.advance(600)
        check(rig.work.noSlotLeft, "ten minutes on, reopening SkyCut is the way back")
        gate.open()
        other.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }

    group("recovery: an attempt older than a success of its kind doesn't keep the kind off")
    do {
        let rig = RecoveryRig()
        let gate = Gate(), second = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "one Vision attempt")
        let beside = rig.start(.vision) { second.pass(); return 2 }
        check(await eventually { second.started == 1 }, "and one beside it")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil && beside.result != nil }, "both late")
        second.open()
        check(await eventually { rig.ledger.snapshot().proven == [.vision] }, "the second one comes back with its answer: Vision works")
        let next = rig.start(.vision) { 3 }
        check(await eventually { next.result != nil }, "the next call answers")
        check(succeeded(next, 3), "by running (\(String(describing: next.result)))")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }

    group("recovery: a confirmed stop makes the old attempts stale at once; only a fresh attempt ends the checking")
    do {
        let rig = RecoveryRig()
        let gate = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "a Vision attempt started on the running instance")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "answered at its 15 s deadline; it never returns")
        check(await eventually { rig.monitor.refresh(); return rig.monitor.report.state == .slow }, "SkyCut is slow")
        press(rig.restart)
        check(await eventually(5) { rig.monitor.report.restart == .stopped(checking: true) }, "the person's restart stopped it: checking")
        check(await eventually { rig.monitor.report.state == .normal }, "nothing of SkyCut's waits on a service that is gone")
        let english = Locale(identifier: "en")
        check(NeuralEngineWords.skyCut(rig.monitor.report, locale: english) != "Working normally",
              "but SkyCut doesn't say it works before it does (\(NeuralEngineWords.skyCut(rig.monitor.report, locale: english)))")
        let hint = NeuralEngineStatusJSON.hint(rig.monitor.report, locale: english)
        checkEqual(hint, "Stopped. Checking whether SkyCut’s next try works…", "nor does get_status's hint")

        // The replacement doesn't run yet (it comes on demand): SkyCut's next call is what wakes it.
        let next = rig.start(.vision) { 2 }
        check(await eventually { next.result != nil }, "with no service running yet, the next Vision call answers")
        check(succeeded(next, 2), "by running (\(String(describing: next.result)))")
        check(await eventually { rig.monitor.report.restart == .stopped(checking: false) }, "and that fresh attempt's success ends the checking")
        checkEqual(NeuralEngineWords.skyCut(rig.monitor.report, locale: english), "Working normally", "now it works, and SkyCut says so")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }
    do {
        let rig = RecoveryRig()
        let gate = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "an attempt on the instance to be stopped")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "late")
        press(rig.restart)
        check(await eventually(5) { rig.monitor.report.restart == .stopped(checking: true) }, "stopped: checking")
        rig.clock.advance(1)
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "the old attempt returns after the stop, with its answer")
        rig.monitor.refresh()
        checkEqual(rig.monitor.report.restart, .stopped(checking: true), "an old attempt's success proves nothing about the new instance")
        rig.finds(second)
        rig.monitor.refresh()
        checkEqual(rig.monitor.report.restart, .stopped(checking: true), "nor does seeing the new instance run")
        let fresh = rig.start(.vision) { 5 }
        check(await eventually { succeeded(fresh, 5) }, "a fresh attempt on the new instance succeeds")
        check(await eventually { rig.monitor.report.restart == .stopped(checking: false) }, "which ends the checking")
    }

    group("recovery: replaced while the password dialog is up: neither a voice line nor the restart's end shows that pictures are recognised again")
    do {
        let rig = RecoveryRig(), gate = Gate(), dialog = Gate()
        rig.recorder.onRun = { dialog.pass() }
        rig.recorder.answer = .init(status: 1, error: "execution error: The command exited with a non-zero status. (65)\n")
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "a Vision attempt on the running instance")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "late; it never returns")
        press(rig.restart)
        check(await eventually(5) { dialog.started == 1 }, "the dialog is up")
        rig.finds(second)
        let line = rig.start(.voice) { 2 }
        check(await eventually { succeeded(line, 2) }, "a voice line read on the new instance")
        dialog.open()
        check(await eventually(5) { rig.monitor.report.restart == .targetGone }, "the script found the old one gone")
        let english = Locale(identifier: "en")
        rig.monitor.refresh()
        checkEqual(NeuralEngineWords.skyCut(rig.monitor.report, locale: english), "Not confirmed to work again yet (picture recognition)",
                   "picture recognition hasn't worked since: SkyCut says so, and doesn't say it works")
        let status = NeuralEngineStatusJSON.json(rig.monitor.report, readSecondsAgo: 0, locale: english)
        checkEqual(status["hint"]?.stringValue,
                   "Not confirmed to work again yet (picture recognition) Nothing was stopped: it had already ended or restarted",
                   "and get_status says both that and the outcome")
        checkEqual(status["skycut"]?["unproven"], ["picture_recognition"], "and names what it is, for the AI")
        let fresh = rig.start(.vision) { 3 }
        check(await eventually { succeeded(fresh, 3) }, "a picture recognised on the new instance")
        check(await eventually { rig.monitor.refresh(); return NeuralEngineWords.skyCut(rig.monitor.report, locale: english) == "Working normally" },
              "now it does")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }
    do {
        let rig = RecoveryRig(), gate = Gate()
        let hung = rig.start(.vision) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "another one, with no restart asked for")
        rig.timers.advance(15.1)
        check(await eventually { hung.result != nil }, "late; it never returns")
        rig.finds(second)
        check(await eventually { rig.monitor.refresh(); return rig.monitor.report.state == .normal }, "replaced by itself: nothing waits any more")
        let status = NeuralEngineStatusJSON.json(rig.monitor.report, readSecondsAgo: 0, locale: Locale(identifier: "en"))
        check(status != ["state": "normal"], "but get_status doesn't answer as in normal times: picture recognition hasn't worked since (\(status))")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }
}
