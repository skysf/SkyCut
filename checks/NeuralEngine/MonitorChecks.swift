import Foundation
@testable import SrtFlow

// The monitor (plan 6.1, 8.2): it reads the service only while something of SkyCut's is late or the Settings row shows, never
// at launch, and its one report follows the ledger. A fake service and a hand-moved clock: no stuck service needed.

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
    group("monitor: nothing read at launch or in normal times; readings only while late or Settings shows")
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

    monitor.settingsAppeared()
    try? await Task.sleep(for: .milliseconds(300))
    check(service.readings > settled, "the Settings row on screen: readings run (\(service.readings - settled))")
    monitor.settingsDisappeared()
    try? await Task.sleep(for: .milliseconds(100))
    let hidden = service.readings
    try? await Task.sleep(for: .milliseconds(300))
    checkEqual(service.readings, hidden, "the row gone: readings stop")
    check(monitor.report.available != nil, "whether this Mac has a Neural Engine was read once, off the main actor")

    let blind = NeuralEngineMonitor(ledger: NeuralEngineLedger(clock: ManualClock().reading), reader: { nil })
    blind.readingInterval = .milliseconds(40)
    blind.settingsAppeared()
    try? await Task.sleep(for: .milliseconds(200))
    blind.refresh()
    check(blind.report.service == .notRead && blind.report.serviceRunning == nil, "a service that couldn't be looked up isn't said to have stopped running")
    blind.settingsDisappeared()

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
    check(pillMonitor.showsPill, "the person clicked Restart… there: the pill stays, so the wait and Cancel are seen")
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
}
