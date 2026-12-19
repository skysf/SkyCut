import Foundation
@testable import SrtFlow

// The monitor (plan 6.1, 8.2): it reads the service only while something of SkyCut's is late or the service's line shows (Settings,
// the popover), never at launch, says busy or idle within seconds of showing it, and its one report follows the ledger. A fake
// service and a hand-moved clock: no stuck service needed.

/// A fake service that counts its readings.
final class FakeService: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var instance: NeuralEngineState.Instance? = NeuralEngineState.Instance(pid: 777, started: 1_000)
    var cpu = 0.0
    var cpuPerReading = 50.0
    let clock: ManualClock

    init(clock: ManualClock) { self.clock = clock }

    var readings: Int { lock.withLock { count } }

    func read() -> NeuralEngineState.Reading {
        lock.withLock {
            count += 1
            cpu += cpuPerReading
            return .init(at: clock.now, instance: instance, cpuSeconds: instance == nil ? nil : cpu)
        }
    }
}

@MainActor func runMonitorChecks() async {
    group("monitor: nothing read at launch or in normal times; readings only while late or the service's line shows")
    let clock = ManualClock()
    let ledger = NeuralEngineLedger(clock: clock.reading)
    let service = FakeService(clock: clock)
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { service.read() })
    monitor.readingInterval = .milliseconds(40)
    monitor.refreshInterval = .milliseconds(40)
    try? await Task.sleep(for: .milliseconds(200))
    checkEqual(service.readings, 0, "made, and nothing read (nothing sampled at launch)")
    checkEqual(monitor.report.state, .normal, "normal")

    let id = ledger.begin(.vision, instance: service.instance)
    try? await Task.sleep(for: .milliseconds(200))
    checkEqual(service.readings, 0, "an attempt inside its deadline reads nothing")
    clock.advance(16)
    try? await Task.sleep(for: .milliseconds(200))
    checkEqual(monitor.report.state, .slow, "past Vision's soft deadline the report says slow (its own refresh, no call needed)")
    checkEqual(monitor.report.unavailable, [.pictureRecognition], "picture recognition unavailable")
    check(service.readings >= 1, "late: the service is read (\(service.readings) readings)")
    check(monitor.report.since != nil, "since when")

    ledger.end(id, succeeded: true)
    try? await Task.sleep(for: .milliseconds(200))
    checkEqual(monitor.report.state, .normal, "the attempt's success makes it normal")
    let settled = service.readings
    try? await Task.sleep(for: .milliseconds(300))
    checkEqual(service.readings, settled, "normal again: no more readings")

    monitor.lineAppeared()
    try? await Task.sleep(for: .milliseconds(300))
    check(service.readings > settled, "the Settings row on screen: readings run (\(service.readings - settled))")
    monitor.lineDisappeared()
    try? await Task.sleep(for: .milliseconds(100))
    let hidden = service.readings
    try? await Task.sleep(for: .milliseconds(300))
    checkEqual(service.readings, hidden, "the row gone: readings stop")
    check(monitor.report.available != nil, "whether this Mac has a Neural Engine was read once, off the main actor")

    let asked = Gate()
    asked.open()
    let blind = NeuralEngineMonitor(ledger: NeuralEngineLedger(clock: ManualClock().reading), reader: { asked.pass(); return nil })
    blind.readingInterval = .milliseconds(40)
    blind.lineAppeared()
    check(await eventually(5) { asked.started >= 1 }, "a service that can't be looked up is asked for")
    try? await Task.sleep(for: .milliseconds(100))
    blind.refresh()
    check(blind.report.service == .notRead && blind.report.serviceRunning == nil, "a service that couldn't be looked up isn't said to have stopped running")
    blind.lineDisappeared()
    await lineChecks()

    group("monitor: stuck from the ledger's readings, and the pill")
    let stuckClock = ManualClock()
    let stuckLedger = NeuralEngineLedger(clock: stuckClock.reading)
    let quiet = FakeService(clock: stuckClock)
    let stuckMonitor = NeuralEngineMonitor(ledger: stuckLedger, reader: { quiet.read() })
    stuckMonitor.readingInterval = .seconds(3_600)   // only the readings fed below count
    let instance = NeuralEngineState.Instance(pid: 778, started: 2_000)
    quiet.instance = instance   // its one sampled reading, if any, is of the same instance
    let hung = stuckLedger.begin(.classifier, instance: instance)
    var cpu = 0.0
    for _ in 0..<13 {
        stuckLedger.record(.init(at: stuckClock.now, instance: instance, cpuSeconds: cpu))
        stuckClock.advance(60)
        cpu += 59
    }
    stuckMonitor.refresh()
    checkEqual(stuckMonitor.report.state, .stuck, "late 13 minutes with the instance busy in every reading: stuck")
    check(stuckMonitor.report.showsPill, "stuck shows the pill")
    checkEqual(stuckMonitor.report.unavailable, [.soundLabels], "sound labels unavailable")
    if case .busy(let minutes) = stuckMonitor.report.service {
        checkEqual(minutes, 12, "the service's own line: busy for the 12 minutes of these readings")
    } else {
        check(false, "the service's line says busy (\(stuckMonitor.report.service))")
    }
    stuckLedger.end(hung, succeeded: false)
    stuckMonitor.refresh()
    checkEqual(stuckMonitor.report.state, .stuck, "an error is no recovery: still stuck")
    stuckLedger.end(stuckLedger.begin(.classifier, instance: instance), succeeded: true)
    stuckMonitor.refresh()
    checkEqual(stuckMonitor.report.state, .normal, "a success of the kind on the same instance: normal")

    group("monitor: a restart asked for by the AI keeps the pill through the password, its outcome and SkyCut's next success")
    let pillClock = ManualClock()
    let pillLedger = NeuralEngineLedger(clock: pillClock.reading)
    let pillMonitor = NeuralEngineMonitor(ledger: pillLedger, reader: { .init(at: pillClock.now, instance: instance, cpuSeconds: 1) })
    pillMonitor.slotsGone = { false }
    pillMonitor.readingInterval = .seconds(3_600)
    let wait = pillLedger.begin(.vision, instance: instance)
    pillClock.advance(20)
    pillMonitor.refresh()
    check(pillMonitor.report.state == .slow && !pillMonitor.showsPill, "slow: no pill yet")
    pillMonitor.aiRequested()
    check(pillMonitor.showsPill, "the AI asked: the pill")
    pillMonitor.restartChanged(.waitingForPassword, detail: nil)
    check(pillMonitor.showsPill, "the person clicked Restart… there: the pill stays, so the wait is seen")
    pillMonitor.restartChanged(.cancelled, detail: "User canceled.")
    check(pillMonitor.showsPill, "cancelled: the pill stays with its outcome")
    pillMonitor.later()
    check(!pillMonitor.showsPill, "until Later")
    pillMonitor.aiRequested()
    pillMonitor.restartChanged(.waitingForPassword, detail: nil)
    pillLedger.stop(instance, gone: true)
    pillMonitor.restartChanged(.stopped(checking: true), detail: "exit 0")
    check(pillMonitor.showsPill, "stopped, checking: still there")
    pillClock.advance(1)
    pillLedger.end(wait, succeeded: true)
    pillMonitor.refresh()
    checkEqual(pillMonitor.report.restart, .stopped(checking: true), "an attempt from before the stop returning with its answer proves nothing")
    check(pillMonitor.showsPill, "so the pill stays")
    let fresh = pillLedger.begin(.vision, instance: nil)
    pillClock.advance(1)
    pillLedger.end(fresh, succeeded: true)
    pillMonitor.refresh()
    checkEqual(pillMonitor.report.restart, .stopped(checking: false), "the success of one begun after it ends the checking")
    check(!pillMonitor.showsPill, "and takes the pill away")
    pillMonitor.restartChanged(.waitingForPassword, detail: nil)
    check(!pillMonitor.showsPill, "a restart started in Settings doesn't bring the pill")
    pillMonitor.restartChanged(.cancelled, detail: nil)

    // Outcomes that stopped nothing for certain, with the service gone: the pill stays until they are read or SkyCut works.
    // (The reading after each outcome finds nothing: the service is gone.)
    pillMonitor.reader = { .init(at: pillClock.now, instance: nil, cpuSeconds: nil) }
    for (pid, outcome) in [(Int32(780), NeuralEngineStatusReport.Restart.targetGone), (781, .cannotTell)] {
        let running = NeuralEngineState.Instance(pid: pid, started: 3_000 + Double(pid))
        _ = pillLedger.begin(.vision, instance: running)
        pillClock.advance(20)
        pillMonitor.refresh()
        pillMonitor.aiRequested()
        pillMonitor.restartChanged(.waitingForPassword, detail: nil)
        pillLedger.stop(running, gone: true)
        pillMonitor.restartChanged(outcome, detail: "-")
        check(pillMonitor.report.state == .normal && pillMonitor.showsPill, "\(outcome): nothing waits any more, and the pill stays with its outcome")
        pillLedger.end(pillLedger.begin(.vision, instance: nil), succeeded: true)
        pillMonitor.refresh()
        check(!pillMonitor.showsPill, "\(outcome): SkyCut's next success takes it away")
    }
    await pillGoesChecks()
}

/// A minute of «Checking…» looks broken (the user's first try of 0.18.86): once the line shows, two readings 5 s apart decide it.
@MainActor private func lineChecks() async {
    group("monitor: the service's line says busy or idle within seconds of being shown; the readings stuck rests on stay a minute apart")
    for (cpu, expected) in [(4.9, NeuralEngineStatusReport.Service.busy(minutes: 0)), (0.01, .idle)] {
        let clock = ManualClock(), service = FakeService(clock: clock), ledger = NeuralEngineLedger(clock: clock.reading)
        service.cpuPerReading = cpu
        let shown = NeuralEngineMonitor(ledger: ledger, reader: { service.read() })
        check(shown.readingInterval == .seconds(60) && shown.glanceInterval == .seconds(5), "readings every minute; quick ones 5 s apart")
        shown.readingInterval = .seconds(3_600)   // only its first one
        shown.glanceInterval = .milliseconds(40)
        try? await Task.sleep(for: .milliseconds(150))
        checkEqual(service.readings, 0, "not shown: nothing is read")
        shown.lineAppeared()
        check(await eventually(5) { shown.report.serviceRunning == true }, "shown: read at once, running")
        checkEqual(shown.report.service, .notRead, "busy or idle not known yet: checking")
        clock.advance(5)
        check(await eventually(5) { shown.report.service == expected }, "5 s later: \(expected) (\(shown.report.service))")
        try? await Task.sleep(for: .milliseconds(100))
        let read = service.readings
        try? await Task.sleep(for: .milliseconds(300))
        checkEqual(service.readings, read, "known: no more quick readings")
        checkEqual(ledger.snapshot().readings.count, 1, "and the rules for stuck have seen one reading")

        // Another instance takes over: checking again, for seconds.
        service.instance = NeuralEngineState.Instance(pid: 779, started: 5_000)
        ledger.record(service.read())
        check(await eventually(5) { shown.report.service == .notRead }, "another instance: checking")
        clock.advance(5)
        check(await eventually(5) { shown.report.service == expected }, "and 5 s later \(expected)")
        service.instance = NeuralEngineState.Instance(pid: 780, started: 6_000)
        ledger.record(service.read())
        check(await eventually(5) { shown.report.service == .notRead }, "yet another one")
        shown.lineDisappeared()
        try? await Task.sleep(for: .milliseconds(150))
        let closed = service.readings
        try? await Task.sleep(for: .milliseconds(300))
        checkEqual(service.readings, closed, "the line gone: nothing is read, known or not")
    }
    // With the App's own intervals, on whatever service this Mac or the runner has (read only): seconds, never the minute.
    let real = NeuralEngineMonitor(ledger: NeuralEngineLedger()), start = ProcessInfo.processInfo.systemUptime
    real.lineAppeared()
    check(await eventually(30) { real.report.service != .notRead }, "the real service, read as the App reads it, is known within seconds")
    print("    (known after \(String(format: "%.1f", ProcessInfo.processInfo.systemUptime - start)) s: \(real.report.service))")
    real.lineDisappeared()
}

/// After a restart started from it, the pill goes by itself ten minutes after the last thing waited, unless a restart runs or an
/// attempt still holds a slot; what is unproven stays so in the report (CXNE4, the pill's rule).
@MainActor private func pillGoesChecks() async {
    group("monitor: after a restart the pill goes by itself ten minutes after the last thing waited")
    let clock = ManualClock(), instance = NeuralEngineState.Instance(pid: 790, started: 4_000)
    let ledger = NeuralEngineLedger(clock: clock.reading)
    let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
    monitor.slotsGone = { false }
    let hung = ledger.begin(.vision, instance: instance), sounds = ledger.begin(.classifier, instance: instance)
    clock.advance(200)
    monitor.refresh()
    monitor.aiRequested()
    monitor.restartChanged(.waitingForPassword, detail: nil)
    ledger.end(sounds, succeeded: false)
    clock.advance(700)
    monitor.refresh()
    check(monitor.showsPill, "while a restart runs it stays, however long")
    ledger.stop(instance, gone: true)
    monitor.restartChanged(.stopped(checking: true), detail: "exit 0")
    clock.advance(599)
    monitor.refresh()
    check(monitor.showsPill && monitor.report.state == .normal, "nothing waits any more: it stays for ten minutes, with the outcome")
    clock.advance(2)
    monitor.refresh()
    check(monitor.showsPill, "and on while an attempt from before still holds its slot")
    ledger.end(hung, succeeded: false)
    check(await eventually(2) { !monitor.showsPill }, "which came back: now it goes")
    checkEqual(monitor.report.unproven, [.pictureRecognition, .soundLabels], "what hasn't worked since is still not said to work, by name")
    let english = Locale(identifier: "en")
    checkEqual(NeuralEngineWords.skyCut(monitor.report, locale: english), "Not confirmed to work again yet (picture recognition and sound labels)", "in Settings")
    checkEqual(NeuralEngineStatusJSON.json(monitor.report, readSecondsAgo: nil, locale: english)["skycut"]?["unproven"],
               ["picture_recognition", "sound_labels"], "and in get_status")
    let again = ledger.begin(.vision, instance: nil)
    clock.advance(20)
    monitor.refresh()
    monitor.aiRequested()
    check(monitor.showsPill, "new waiting the AI asks about brings it back as before")
    ledger.end(again, succeeded: false)

    // A second restart from the pill, its dialog up for the whole ten minutes, and nothing looked meanwhile: the outcome is seen.
    let longClock = ManualClock(), longLedger = NeuralEngineLedger(clock: longClock.reading)
    let long = NeuralEngineMonitor(ledger: longLedger, reader: { nil })
    long.slotsGone = { false }
    let before = longLedger.begin(.vision, instance: instance)
    longClock.advance(20)
    long.refresh()
    long.aiRequested()
    long.restartChanged(.waitingForPassword, detail: nil)
    longLedger.end(before, succeeded: false)
    longLedger.stop(instance, gone: true)
    long.restartChanged(.stopped(checking: true), detail: "exit 0")
    longClock.advance(60)
    long.restartChanged(.waitingForPassword, detail: nil)
    longClock.advance(600)
    long.restartChanged(.cancelled, detail: nil)
    check(long.showsPill, "a restart that ends after ten minutes: the pill stays with its outcome")
    longClock.advance(599)
    long.refresh()
    check(long.showsPill, "for ten minutes from that end")
    longClock.advance(2)
    long.refresh()
    check(!long.showsPill, "and no longer")

    // Nothing else looks then (no attempt runs, Settings is closed, nothing changes): its own timer does, once.
    let quietClock = ManualClock(), quietLedger = NeuralEngineLedger(clock: quietClock.reading)
    let quiet = NeuralEngineMonitor(ledger: quietLedger, reader: { nil })
    quiet.slotsGone = { false }
    quiet.pillStays = 1
    quietLedger.end(quietLedger.begin(.vision, instance: instance), succeeded: false)
    let late = quietLedger.begin(.vision, instance: instance)
    quietClock.advance(20)
    quiet.refresh()
    quiet.aiRequested()
    quiet.restartChanged(.waitingForPassword, detail: nil)
    quietLedger.end(late, succeeded: false)
    quietLedger.stop(instance, gone: true)
    quiet.restartChanged(.stopped(checking: true), detail: "exit 0")
    try? await Task.sleep(for: .milliseconds(300))
    quietClock.advance(1.1)   // no refresh follows
    check(quiet.showsPill, "its time has passed, and nothing has looked yet")
    check(await eventually(3) { !quiet.showsPill }, "the one timer looks: the pill goes")
}
