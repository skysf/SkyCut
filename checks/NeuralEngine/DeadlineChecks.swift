import Foundation
@testable import SrtFlow

// NeuralWork reads a call's deadline and its cancellation itself, not only through their timers (which can fire late on a busy
// Mac): before it starts queued work, right before the work runs on its thread, and when the work returns
// (docs/architecture/neural-engine.md section 2, item 2). Here the clock moves and the timers don't fire.

private func isLate<T>(_ outcome: Outcome<T>) -> Bool {
    if case .failure(.late)? = outcome.result { return true }
    return false
}

private func isCancelled<T>(_ outcome: Outcome<T>) -> Bool {
    if case .failure(.cancelled)? = outcome.result { return true }
    return false
}

func runDeadlineChecks() async {
    group("deadline: queued work past it, or cancelled, never starts when a slot frees before its timer fires")
    for cancelled in [false, true] {
        let rig = Rig()
        let gate = Gate(), ran = Gate(), flag = Flag()
        ran.open()
        _ = rig.start(.vision, within: 14) { gate.pass(); return 1 }
        _ = rig.start(.classifier, within: 50) { gate.pass(); return 2 }
        check(await eventually { gate.started == 2 }, "two in time hold the in-time slots")
        let (queued, _) = rig.start(.voice, within: 3, stop: { flag.isSet }) { ran.pass(); return 3 }
        check(await eventually { rig.timers.count >= 4 }, "a third call queues (its deadline's and its stop flag's timers are set)")
        if cancelled { flag.set() } else { rig.clock.advance(4) }
        gate.open()
        check(await eventually { queued.result != nil }, "the freed slots answer it")
        check(cancelled ? isCancelled(queued) : isLate(queued), "as \(cancelled ? "cancelled" : "late") (\(String(describing: queued.result)))")
        checkEqual(ran.started, 0, "its work never started")
        check(await eventually { rig.work.counts().total == 0 }, "and holds no slot")
    }

    group("deadline: read again right before the work runs (finding the service took too long, or the call was cancelled meanwhile)")
    do {
        let rig = Rig(scan: 6)
        let ran = Gate()
        ran.open()
        let (slow, _) = rig.start(.vision, within: 5) { ran.pass(); return 1 }
        check(await eventually { slow.result != nil }, "answered")
        check(isLate(slow), "late: its deadline passed before its work could start (\(String(describing: slow.result)))")
        checkEqual(ran.started, 0, "so the work never ran")
        check(await eventually { rig.work.counts().total == 0 }, "and its slot is free")
        checkEqual(rig.ledger.snapshot().open.count, 0, "with no attempt left open")
    }
    do {
        let rig = Rig()
        let ran = Gate(), flag = Flag()
        ran.open()
        rig.instance.onRead = { flag.set() }
        let (stopped, _) = rig.start(.vision, within: 5, stop: { flag.isSet }) { ran.pass(); return 1 }
        check(await eventually { stopped.result != nil }, "answered")
        check(isCancelled(stopped), "cancelled just before its work started (\(String(describing: stopped.result)))")
        checkEqual(ran.started, 0, "so the work never ran")
        check(await eventually { rig.work.counts().total == 0 }, "and its slot is free")
    }

    group("deadline: a result that comes after it (or after a cancel) is no success, whatever the timers do")
    for kind in NeuralEngineState.Kind.allCases {
        let rig = Rig()
        let clock = rig.clock
        let (late, _) = rig.start(kind, within: 5) { clock.advance(6); return 1 }
        check(await eventually { late.result != nil }, "answered")
        check(isLate(late), "\(kind): returned 1 s past its deadline: late, so its caller keeps nothing (\(String(describing: late.result)))")
        check(await eventually { rig.ledger.snapshot().lastSuccess != nil }, "SkyCut's state still counts that its work came back")
    }
    do {
        let rig = Rig()
        let flag = Flag()
        let (stopped, _) = rig.start(.voice, within: 5, stop: { flag.isSet }) { flag.set(); return 1 }
        check(await eventually { stopped.result != nil }, "answered")
        check(isCancelled(stopped), "cancelled while it ran: no success (\(String(describing: stopped.result)))")
    }
}
