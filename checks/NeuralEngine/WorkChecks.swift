import Foundation
@testable import SrtFlow

// NeuralWork (plan 7): one reply exactly once, deadlines, cancellation and the stop flag, slots. Work that never answers stands
// in for a stuck service; the deadlines fire from a hand-moved clock and timer, so nothing here waits on real time but threads.

/// Timers fired by hand: `advance` moves the clock and runs what is due.
final class ManualTimers: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [(at: Double, action: @Sendable () -> Void)] = []
    let clock: ManualClock

    init(clock: ManualClock) { self.clock = clock }

    /// How many timers were set so far and haven't fired.
    var count: Int { lock.withLock { pending.count } }

    var schedule: NeuralWork.Schedule {
        { [self] seconds, action in lock.withLock { pending.append((clock.now + seconds, action)) } }
    }

    func advance(_ seconds: Double) {
        clock.advance(seconds)
        let now = clock.now
        let due = lock.withLock { () -> [@Sendable () -> Void] in
            let ready = pending.filter { $0.at <= now + 1e-9 }.map(\.action)
            pending.removeAll { $0.at <= now + 1e-9 }
            return ready
        }
        due.forEach { $0() }
    }
}

/// Work that waits until opened (a framework call stuck on the service), counting starts and returns.
final class Gate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var startCount = 0
    private var returnCount = 0
    private var isOpen = false

    var started: Int { lock.withLock { startCount } }
    var returned: Int { lock.withLock { returnCount } }

    func pass() {
        lock.withLock { startCount += 1 }
        let open = lock.withLock { isOpen }
        if !open { semaphore.wait() }
        lock.withLock { returnCount += 1 }
    }

    /// Lets every waiting and later call through.
    func open() {
        let waiting = lock.withLock { () -> Int in
            isOpen = true
            return startCount - returnCount
        }
        for _ in 0..<max(0, waiting) { semaphore.signal() }
    }
}

/// One call's outcome, filled in when it answers.
final class Outcome<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<T, NeuralWork.Miss>?
    private var count = 0
    var result: Result<T, NeuralWork.Miss>? { lock.withLock { value } }
    var answers: Int { lock.withLock { count } }
    func set(_ result: Result<T, NeuralWork.Miss>) { lock.withLock { value = result; count += 1 } }
}

/// Waits (real time, at most `seconds`) until `condition` holds.
func eventually(_ seconds: Double = 2, _ condition: () -> Bool) async -> Bool {
    let limit = ProcessInfo.processInfo.systemUptime + seconds
    while ProcessInfo.processInfo.systemUptime < limit {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

struct Rig {
    let clock = ManualClock()
    let timers: ManualTimers
    let ledger: NeuralEngineLedger
    let work: NeuralWork
    let instance = InstanceBox()

    /// `scan`: how long finding the service's instance takes at an attempt's start (the hand-moved clock moves by it).
    init(scan: Double = 0) {
        timers = ManualTimers(clock: clock)
        ledger = NeuralEngineLedger(clock: clock.reading)
        let box = instance, clock = clock
        work = NeuralWork(ledger: ledger, look: {
            let at = clock.now
            clock.advance(scan)
            return .init(instance: box.value, at: at)
        }, schedule: timers.schedule)
    }

    @discardableResult
    func start<T: Sendable>(_ kind: NeuralEngineState.Kind, within: Double, stop: (@Sendable () -> Bool)? = nil,
                            _ body: @escaping @Sendable () throws -> T) -> (Outcome<T>, Task<Void, Never>) {
        let outcome = Outcome<T>()
        let work = work
        let task = Task.detached { outcome.set(await work.run(kind, within: within, stop: stop, body)) }
        return (outcome, task)
    }
}

final class InstanceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: NeuralEngineState.Instance? = NeuralEngineState.Instance(pid: 900, started: 1)
    /// What happens while an attempt's start looks the service up.
    var onRead: @Sendable () -> Void = {}
    var value: NeuralEngineState.Instance? {
        get { onRead(); return lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

func runWorkChecks() async {
    group("work: one reply exactly once (completion, deadline, cancellation, the stop flag)")
    do {
        let rig = Rig()
        let (done, _) = rig.start(.vision, within: 5) { 42 }
        check(await eventually { done.result != nil }, "completion answers")
        if case .success(42)? = done.result {} else { check(false, "with the work's value (\(String(describing: done.result)))") }
        check(await eventually { rig.work.counts().total == 0 }, "and its slot is free")

        let gate = Gate()
        let (late, _) = rig.start(.vision, within: 5) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "the work started")
        rig.timers.advance(4.9)
        try? await Task.sleep(for: .milliseconds(50))
        check(late.result == nil, "before its deadline it waits")
        rig.timers.advance(0.2)
        check(await eventually { late.result != nil }, "its deadline answers while the work still hangs")
        checkEqual(late.result.map { if case .failure(.late) = $0 { true } else { false } }, true, "as late")
        checkEqual(rig.work.counts().perKind[.vision], 1, "and the hung work keeps its slot")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "only its return frees the slot")
        try? await Task.sleep(for: .milliseconds(50))
        checkEqual(late.answers, 1, "the late return doesn't answer twice")

        let soft = Gate()
        let (capped, _) = rig.start(.vision, within: 100) { soft.pass(); return 1 }
        check(await eventually { soft.started == 1 }, "started")
        rig.timers.advance(14.8)
        try? await Task.sleep(for: .milliseconds(50))
        check(capped.result == nil, "a 100 s budget waits at most Vision's soft deadline: not before 15 s")
        rig.timers.advance(0.3)
        check(await eventually { capped.result != nil }, "deadline = min(soft deadline, budget left): 15 s")
        soft.open()

        let held = Gate()
        let (cancelled, task) = rig.start(.classifier, within: 50) { held.pass(); return 1 }
        check(await eventually { held.started == 1 }, "started")
        task.cancel()
        check(await eventually { cancelled.result != nil }, "cancelling the caller's task answers at once")
        checkEqual(cancelled.result.map { if case .failure(.cancelled) = $0 { true } else { false } }, true, "as cancelled")
        checkEqual(rig.work.counts().perKind[.classifier], 1, "the work still holds its slot")
        held.open()
        check(await eventually { rig.work.counts().total == 0 }, "its return frees the slot")

        let flag = Flag()
        let stuck = Gate()
        let (stopped, _) = rig.start(.classifier, within: 50, stop: { flag.isSet }) { stuck.pass(); return 1 }
        check(await eventually { stuck.started == 1 }, "started")
        flag.set()
        rig.timers.advance(NeuralWork.stopPoll + 0.01)
        check(await eventually { stopped.result != nil }, "the job's stop flag answers within a poll")
        checkEqual(stopped.result.map { if case .failure(.cancelled) = $0 { true } else { false } }, true, "as cancelled")
        stuck.open()
        check(await eventually { rig.work.counts().total == 0 }, "everything returned in the end")
    }

    group("work: slots (two in time, four in all, per kind; never reset), queued work dropped at its deadline")
    do {
        let rig = Rig()
        let gate = Gate()
        // Two Vision attempts started together that both block.
        let (first, _) = rig.start(.vision, within: 5) { gate.pass(); return 1 }
        let (second, _) = rig.start(.vision, within: 5) { gate.pass(); return 2 }
        check(await eventually { gate.started == 2 }, "two Vision attempts run at once")
        // A third piece of work queues: two in time already.
        let classifierGate = Gate()
        let (queued, _) = rig.start(.classifier, within: 3) { classifierGate.pass(); return 3 }
        try? await Task.sleep(for: .milliseconds(80))
        checkEqual(classifierGate.started, 0, "with two attempts in time a third waits its turn")
        rig.timers.advance(3.1)
        check(await eventually { queued.result != nil }, "queued work past its deadline is answered")
        checkEqual(queued.result.map { if case .failure(.late) = $0 { true } else { false } }, true, "as late")
        rig.timers.advance(2)
        check(await eventually { first.result != nil && second.result != nil }, "both Vision calls answered at their deadline")
        try? await Task.sleep(for: .milliseconds(80))
        checkEqual(classifierGate.started, 0, "dropped unstarted: it never runs, even with slots free")
        let (full, _) = rig.start(.vision, within: 5) { 9 }
        check(await eventually { full.result != nil }, "a kind whose slots are all held past their deadline answers at once")
        checkEqual(full.result.map { if case .failure(.full) = $0 { true } else { false } }, true, "as full")
        check(!rig.work.noSlotLeft, "held on the current instance: a restart can still help, so no advice to reopen SkyCut")

        // Four in all, across instances: the service replaced, the stale attempts still hold their slots.
        rig.instance.value = NeuralEngineState.Instance(pid: 901, started: 2)
        let voiceGate = Gate()
        let (voice, _) = rig.start(.voice, within: 4) { voiceGate.pass(); return 4 }
        let (sound, _) = rig.start(.classifier, within: 4) { voiceGate.pass(); return 5 }
        check(await eventually { voiceGate.started == 2 }, "after a replacement new attempts start beside the stale ones")
        checkEqual(rig.work.counts().total, 4, "four outstanding in all, two of them stale: nothing resets a count")
        check(rig.work.noSlotLeft, "both Vision slots held by stale work that never returned: reopening SkyCut is the way back")
        let (fifth, _) = rig.start(.classifier, within: 4) { 6 }
        try? await Task.sleep(for: .milliseconds(80))
        check(fifth.result == nil, "a fifth waits (four in all)")
        rig.timers.advance(4.1)
        check(await eventually { voice.result != nil && sound.result != nil && fifth.result != nil }, "every caller answered by its deadline")
        checkEqual(rig.work.counts().total, 4, "the timers fired with every slot blocked; still four held")
        gate.open()
        voiceGate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returns free every slot")
    }

    group("work: a kind with a late attempt still running starts no new ones")
    do {
        let rig = Rig()
        let gate = Gate()
        let (late, _) = rig.start(.vision, within: 50) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "started")
        rig.timers.advance(16)
        check(await eventually { late.result != nil }, "answered at its 15 s deadline")
        let (next, _) = rig.start(.vision, within: 5) { gate.pass(); return 2 }
        check(await eventually { next.result != nil }, "the next Vision call answers at once")
        checkEqual(next.result.map { if case .failure(.waiting) = $0 { true } else { false } }, true, "as waiting")
        checkEqual(gate.started, 1, "and starts nothing")
        let (other, _) = rig.start(.classifier, within: 5) { 7 }
        check(await eventually { other.result != nil }, "other kinds still run")
        if case .success(7)? = other.result {} else { check(false, "the classifier answered (\(String(describing: other.result)))") }
        checkEqual(rig.ledger.evaluation().state, .slow, "the ledger says slow")
        gate.open()
        check(await eventually { rig.ledger.evaluation().state == .normal }, "its late success recovers")
        let (after, _) = rig.start(.vision, within: 5) { 8 }
        check(await eventually { after.result != nil }, "and Vision starts again")
        if case .success(8)? = after.result {} else { check(false, "after recovery (\(String(describing: after.result)))") }
    }

    group("work: late the moment its caller waited out the soft deadline; queued work of a late kind is answered, not started")
    do {
        // Finding the instance took 10 ms, so at its caller's deadline the ledger still counts the attempt 14.99 s old.
        let rig = Rig(scan: 0.01)
        let gate = Gate()
        let (first, _) = rig.start(.vision, within: 50) { gate.pass(); return 1 }
        check(await eventually { gate.started == 1 }, "started")
        rig.timers.advance(14.99)
        check(await eventually { first.result != nil }, "answered at its 15 s deadline")
        check(!rig.ledger.isWaiting(.vision), "the ledger doesn't call it late yet")
        let (next, _) = rig.start(.vision, within: 50) { gate.pass(); return 2 }
        check(await eventually { next.result != nil }, "the next call right after it answers at once")
        checkEqual(next.result.map { if case .failure(.waiting) = $0 { true } else { false } }, true, "as waiting")
        checkEqual(gate.started, 1, "and starts nothing behind the late one")
        gate.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
    }
    do {
        let rig = Rig()
        let gate = Gate(), other = Gate()
        let (late, _) = rig.start(.vision, within: 50) { gate.pass(); return 1 }
        let (sound, _) = rig.start(.classifier, within: 50) { other.pass(); return 2 }
        check(await eventually { gate.started == 1 && other.started == 1 }, "two in time: Vision and the classifier")
        rig.timers.advance(5)   // the next call still has 5 s left when the first one's 15 s are over
        let (queued, _) = rig.start(.vision, within: 50) { gate.pass(); return 3 }
        try? await Task.sleep(for: .milliseconds(50))
        check(queued.result == nil && gate.started == 1, "a second Vision call queues")
        rig.timers.advance(10.1)
        check(await eventually { late.result != nil && queued.result != nil }, "at the first one's deadline both are answered")
        checkEqual(queued.result.map { if case .failure(.waiting) = $0 { true } else { false } }, true, "the queued one as waiting")
        try? await Task.sleep(for: .milliseconds(50))
        checkEqual(gate.started, 1, "the freed in-time slot didn't start it behind the late one")
        gate.open()
        other.open()
        check(await eventually { rig.work.counts().total == 0 }, "returned")
        _ = sound
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
