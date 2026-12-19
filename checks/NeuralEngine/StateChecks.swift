import Foundation
@testable import SrtFlow

// NeuralEngineState's rules (plan 6.2) on a hand-moved uptime clock: no stuck service, no real time.

private typealias State = NeuralEngineState
private let a = State.Instance(pid: 300, started: 1_734_000_000)
private let b = State.Instance(pid: 301, started: 1_734_003_000)

/// Readings of `instance` every 60 s from `from` to `to` (seconds), its CPU growing `share` of a core in each minute `busy` says.
private func feed(_ state: inout State, _ instance: State.Instance?, from: Double, to: Double, cpu: inout Double,
                  busy: (Double) -> Bool) {
    var time = from
    while time <= to + 1e-9 {
        state.record(.init(at: time, instance: instance, cpuSeconds: instance == nil ? nil : cpu))
        cpu += busy(time) ? 58 : 2
        time += 60
    }
}

func runStateChecks() {
    group("state: cold start, slow, stuck and unknown")
    var state = State()
    checkEqual(state.evaluation(at: 10).state, .normal, "cold start is normal, with no busy check")
    checkEqual(state.evaluation(at: 10).service, .notRead, "and the service not read yet")
    state.begin(1, kind: .vision, at: 100, instance: a)
    checkEqual(state.evaluation(at: 114.9).state, .normal, "an attempt inside its soft deadline is not late")
    let slow = state.evaluation(at: 115)
    checkEqual(slow.state, .slow, "past Vision's 15 s it is slow")
    checkEqual(slow.unavailable, [.vision], "picture recognition is unavailable")
    checkEqual(slow.since, 100, "since the attempt's start")
    checkEqual(slow.longestWait, 15, "the longest wait")
    var cpu = 0.0
    feed(&state, a, from: 100, to: 700, cpu: &cpu) { _ in true }
    checkEqual(state.evaluation(at: 699).state, .slow, "under 10 minutes it stays slow, busy or not")
    checkEqual(state.evaluation(at: 700).state, .stuck, "late 10 minutes with the same instance busy in 7 of the last 10 readings: stuck")
    checkEqual(state.evaluation(at: 700).service, .busy(minutes: 10), "the service's own line: busy since the first of these readings, 10 minutes")

    // Busy in only 6 of the last 10 readings: the wait can't be pinned on the service.
    var six = State()
    six.begin(1, kind: .vision, at: 100, instance: a)
    var sixCPU = 0.0
    var minute = 0
    feed(&six, a, from: 100, to: 760, cpu: &sixCPU) { _ in minute += 1; return minute % 5 != 0 && minute % 5 != 2 }
    check(six.busyReadings(of: a) < State.busyNeeded, "the fixture is busy in under 7 of 10 readings (\(six.busyReadings(of: a)))")
    checkEqual(six.evaluation(at: 760).state, .unknown, "late 10 minutes, busy too rarely: unknown")

    var gone = State()
    gone.begin(1, kind: .classifier, at: 0, instance: a)
    gone.record(.init(at: 590, instance: nil, cpuSeconds: nil))
    checkEqual(gone.evaluation(at: 800).state, .unknown, "late 10 minutes with the service not running: unknown")
    checkEqual(gone.evaluation(at: 800).service, .notRunning, "and the service says not running")
    checkEqual(gone.evaluation(at: 800).unavailable, [.classifier], "sound labels unavailable")
    checkEqual(gone.waitingKinds(at: 800), [], "but nothing new waits behind it: there is no service to wait for")
    gone.begin(2, kind: .vision, at: 800, instance: b)
    checkEqual(gone.waitingKinds(at: 900), [.vision], "an attempt that found one running waits for it again")

    var unreadable = State()
    unreadable.begin(1, kind: .voice, at: 0, instance: a)
    for time in stride(from: 0.0, through: 660, by: 60) { unreadable.record(.init(at: time, instance: a, cpuSeconds: nil)) }
    checkEqual(unreadable.evaluation(at: 660).state, .unknown, "late 10 minutes, the service unreadable: unknown")
    checkEqual(unreadable.evaluation(at: 660).service, .unreadable, "and the service says it can't be read")

    group("state: one reading, readings under a minute apart")
    var one = State()
    one.begin(1, kind: .vision, at: 0, instance: a)
    one.record(.init(at: 30, instance: a, cpuSeconds: 1_000))
    checkEqual(one.evaluation(at: 700).service, .notRead, "one reading says nothing about busy")
    checkEqual(one.evaluation(at: 700).state, .unknown, "so a 10-minute wait is unknown, never stuck")
    one.record(.init(at: 80, instance: a, cpuSeconds: 1_050))
    checkEqual(one.busyReadings(of: a), 0, "two readings 50 s apart give the rules for stuck no verdict either")
    checkEqual(one.evaluation(at: 700).service, .busy(minutes: 0), "only the service's own line says busy, and no length")
    one.record(.init(at: 140, instance: a, cpuSeconds: 1_100))
    checkEqual(one.evaluation(at: 700).service, .busy(minutes: 1), "60 s apart: 50 s of CPU in that minute is busy, for that minute (never its 18 min of CPU)")

    group("state: how long the service has been busy: its current stretch of busy readings, never its lifetime's CPU time")
    var stretch = State()
    var lifetime = 170_000.0   // two days of CPU before SkyCut first read it
    feed(&stretch, a, from: 0, to: 300, cpu: &lifetime) { _ in true }
    checkEqual(stretch.evaluation(at: 300).service, .busy(minutes: 5), "busy in every reading over 5 minutes: busy for 5 min")
    feed(&stretch, a, from: 360, to: 2_700, cpu: &lifetime) { _ in true }
    checkEqual(stretch.evaluation(at: 2_700).service, .busy(minutes: 45), "and on for 45 min, longer than the readings it keeps")
    stretch.record(.init(at: 2_760, instance: a, cpuSeconds: nil))
    lifetime += 58
    feed(&stretch, a, from: 2_820, to: 2_880, cpu: &lifetime) { _ in true }
    checkEqual(stretch.evaluation(at: 2_880).service, .busy(minutes: 48), "one reading that couldn't be read ends nothing: the next covers its minute")
    feed(&stretch, a, from: 2_940, to: 3_240, cpu: &lifetime) { _ in false }
    checkEqual(stretch.evaluation(at: 3_240).service, .idle, "then idle")
    feed(&stretch, a, from: 3_300, to: 3_480, cpu: &lifetime) { _ in true }
    checkEqual(stretch.evaluation(at: 3_480).service, .busy(minutes: 3), "busy again after an idle gap: only this stretch")
    stretch.record(.init(at: 3_540, instance: nil, cpuSeconds: nil))
    stretch.record(.init(at: 3_600, instance: b, cpuSeconds: 5))
    stretch.record(.init(at: 3_660, instance: b, cpuSeconds: 60))
    checkEqual(stretch.evaluation(at: 3_660).service, .busy(minutes: 1), "another instance starts its own stretch")
    // Settings closed for three hours: nothing was read, and the service was busy two thirds of the time.
    stretch.record(.init(at: 14_460, instance: b, cpuSeconds: 60 + 7_200))
    checkEqual(stretch.evaluation(at: 14_460).service, .notRead, "after a pause in the readings the first one says nothing yet")
    stretch.record(.init(at: 14_520, instance: b, cpuSeconds: 60 + 7_200 + 55))
    checkEqual(stretch.evaluation(at: 14_520).service, .busy(minutes: 1), "and the next one counts from it, never across the pause")
    // The service can't be read for half an hour: readings come, without its CPU time.
    var unread = State()
    var unreadCPU = 0.0
    feed(&unread, a, from: 0, to: 300, cpu: &unreadCPU) { _ in true }
    for time in stride(from: 360.0, through: 2_100, by: 60) { unread.record(.init(at: time, instance: a, cpuSeconds: nil)) }
    feed(&unread, a, from: 2_160, to: 2_220, cpu: &unreadCPU) { _ in true }
    checkEqual(unread.evaluation(at: 2_220).service, .busy(minutes: 1), "half an hour nobody could measure is never counted as busy")

    quickReadings()

    group("state: recovery needs a current-instance success; errors and time never recover")
    var errored = State()
    errored.begin(1, kind: .vision, at: 0, instance: a)
    errored.end(1, at: 40, succeeded: false)
    checkEqual(errored.evaluation(at: 41).state, .slow, "a late attempt that returns an error leaves the kind late")
    checkEqual(errored.evaluation(at: 5_000).state, .slow, "and waiting alone never makes it normal (hysteresis)")
    checkEqual(errored.evaluation(at: 5_000).longestWait, 40, "its wait is the 40 s it waited, not the hour since")
    errored.begin(2, kind: .vision, at: 5_000, instance: a)
    errored.end(2, at: 5_000.2, succeeded: true)
    checkEqual(errored.evaluation(at: 5_001).state, .normal, "a later success of the same kind on the current instance is the proof")

    var lateSuccess = State()
    lateSuccess.begin(1, kind: .classifier, at: 0, instance: a)
    checkEqual(lateSuccess.evaluation(at: 200).state, .slow, "the classifier late past 180 s")
    lateSuccess.end(1, at: 250, succeeded: true)
    checkEqual(lateSuccess.evaluation(at: 251).state, .normal, "the late attempt itself succeeding recovers (its networks are compiled now)")
    checkEqual(lateSuccess.succeeded[.classifier], 250, "the success is noted")

    group("state: after the person's stop, only what had waited or was on its way has something to prove")
    var idle = State()
    idle.see(a, at: 0)
    idle.stop(a, gone: true, at: 1)
    checkEqual(idle.unproven, [], "nothing of SkyCut's waited: nothing to prove")
    var restarted = State()
    restarted.begin(1, kind: .vision, at: 0, instance: a)
    restarted.begin(2, kind: .classifier, at: 10, instance: a)
    restarted.see(a, at: 30)
    restarted.stop(a, gone: true, at: 31)
    checkEqual(restarted.unproven, [.vision, .classifier], "a late kind and one on its way")
    checkEqual(restarted.evaluation(at: 32).state, .normal, "nothing waits any more")
    restarted.begin(3, kind: .voice, at: 33, instance: nil)
    restarted.end(3, at: 34, succeeded: true)
    checkEqual(restarted.unproven, [.vision, .classifier], "a voice line says nothing about picture recognition")
    restarted.begin(4, kind: .vision, at: 35, instance: nil)
    restarted.end(4, at: 36, succeeded: true)
    checkEqual(restarted.unproven, [.classifier], "a picture recognised shows picture recognition, not sound labels")
    restarted.begin(5, kind: .classifier, at: 37, instance: nil)
    restarted.end(5, at: 38, succeeded: true)
    checkEqual(restarted.unproven, [], "sound labels once they come too")
    var again = State()
    again.begin(1, kind: .vision, at: 0, instance: a)
    again.begin(2, kind: .voice, at: 1, instance: a)
    again.stop(a, gone: true, at: 20)
    again.begin(3, kind: .voice, at: 21, instance: nil)
    again.end(3, at: 22, succeeded: true)
    checkEqual(again.unproven, [.vision], "a voice line that had waited too shows only itself")
    again.see(b, at: 30)
    again.stop(b, gone: true, at: 31)
    checkEqual(again.unproven, [.vision], "a second restart before any look doesn't make picture recognition proven")
    again.record(.init(at: 40, instance: State.Instance(pid: 302, started: 1_734_006_000), cpuSeconds: 1))
    again.see(a, at: 35)
    checkEqual(again.instance?.pid, 302, "the click's scan from before a newer reading changes nothing")

    // Replaced by itself (or someone else) while the password dialog is up: what was late on it isn't shown to work either.
    var away = State()
    away.begin(1, kind: .vision, at: 0, instance: a)
    away.begin(2, kind: .classifier, at: 0, instance: a)
    away.begin(3, kind: .voice, at: 195, instance: a)
    away.record(.init(at: 200, instance: b, cpuSeconds: 1))
    checkEqual(away.unproven, [.vision, .classifier], "the kinds late when their instance was replaced, though nothing had asked for the state since")
    checkEqual(away.evaluation(at: 200).state, .normal, "nothing waits any more")
    away.begin(4, kind: .voice, at: 201, instance: b)
    away.end(4, at: 202, succeeded: true)
    away.stop(a, gone: true, at: 203)   // the restart's script finds the old one gone
    checkEqual(away.unproven, [.vision, .classifier], "a voice line read in between proves neither, and the restart's end proves nothing more")
    away.begin(5, kind: .vision, at: 204, instance: b)
    away.end(5, at: 205, succeeded: true)
    checkEqual(away.unproven, [.classifier], "a picture recognised on the new one proves picture recognition only")
    away.stop(a, gone: true, at: 206)
    checkEqual(away.unproven, [.classifier], "which the old one's end doesn't take back")
    away.begin(6, kind: .classifier, at: 207, instance: b)
    away.end(6, at: 208, succeeded: true)
    checkEqual(away.unproven, [], "each kind by its own success")

    var two = State()
    two.begin(1, kind: .vision, at: 0, instance: a)
    two.begin(2, kind: .vision, at: 1, instance: a)
    two.end(2, at: 2, succeeded: true)
    checkEqual(two.evaluation(at: 100).state, .normal, "an attempt older than a success of its kind no longer makes it late")
    checkEqual(two.waitingKinds(at: 100), [], "and is not a reason to hold new attempts back")

    group("state: replacement makes older attempts stale; no instance binds to the first seen")
    var replaced = State()
    replaced.begin(1, kind: .vision, at: 0, instance: a)
    checkEqual(replaced.evaluation(at: 30).state, .slow, "late on instance A")
    replaced.record(.init(at: 40, instance: b, cpuSeconds: 1))
    checkEqual(replaced.evaluation(at: 41).state, .normal, "B replaced A: A's waits are stale and don't count")
    checkEqual(replaced.waitingKinds(at: 41), [], "a stale attempt holds back nothing (it only holds its slot)")
    checkEqual(replaced.unproven, [.vision], "and picture recognition isn't shown to work on B yet")
    replaced.end(1, at: 50, succeeded: true)
    checkEqual(replaced.unproven, [.vision], "a stale attempt's success is no proof for B")
    var quick = State()
    quick.begin(1, kind: .vision, at: 0, instance: a)
    quick.record(.init(at: 5, instance: b, cpuSeconds: 1))
    checkEqual(quick.unproven, [], "an attempt that wasn't late when its instance was replaced by itself leaves nothing to prove")
    replaced.begin(2, kind: .vision, at: 60, instance: b)
    checkEqual(replaced.evaluation(at: 80).state, .slow, "after a replacement the next call starts a fresh attempt, which can be late")

    // Looks count in the order they were taken. An older one can arrive late: a reading whose `ps` took a moment, a lookup
    // remembered from before, an attempt whose thread came late.
    var order = State()
    order.begin(1, kind: .vision, at: 0, instance: a)
    order.record(.init(at: 40, instance: b, cpuSeconds: 1))
    order.record(.init(at: 39, instance: a, cpuSeconds: 900))
    checkEqual(order.instance, b, "a reading from before the replacement, arriving after it, changes nothing")
    checkEqual(order.slotHolders, [1], "the old attempt stays what it was: it only holds its slot")
    order.begin(2, kind: .vision, at: 41, instance: a, seenAt: 38)
    checkEqual(order.open[2]?.instance, b, "an attempt started on an older lookup belongs to the instance that runs")
    order.record(.init(at: 60, instance: nil, cpuSeconds: nil))
    order.record(.init(at: 55, instance: b, cpuSeconds: 2))
    checkEqual(order.slotHolders, [1, 2], "none running since 60: a reading from 55 doesn't bring it back")
    order.begin(3, kind: .vision, at: 61, instance: nil)
    checkEqual(order.waitingKinds(at: 80), [.vision], "an attempt begun with none running may be what wakes it: new work waits behind that one")

    var unsure = State()
    unsure.record(.init(at: 10, instance: a, cpuSeconds: 1))
    unsure.begin(1, kind: .vision, at: 20, instance: nil, seenAt: -.infinity)
    checkEqual(unsure.open[1]?.instance, a, "a look that failed finds nothing out: the attempt belongs to the instance known to run")
    checkEqual(unsure.dormantSince, nil, "which isn't taken for gone")

    var unbound = State()
    unbound.begin(1, kind: .voice, at: 0, instance: nil)
    checkEqual(unbound.evaluation(at: 61).state, .slow, "an attempt begun with no service running counts")
    unbound.record(.init(at: 70, instance: a, cpuSeconds: 10))
    checkEqual(unbound.open[1]?.instance, a, "and belongs to the first instance seen")
    checkEqual(unbound.evaluation(at: 71).state, .slow, "still late, now on A")
    unbound.end(1, at: 80, succeeded: true)
    checkEqual(unbound.evaluation(at: 81).state, .normal, "its success on A recovers")

    var exited = State()
    exited.record(.init(at: 0, instance: a, cpuSeconds: 1))
    exited.begin(1, kind: .vision, at: 10, instance: nil)   // the lookup found none running, though A was seen before
    checkEqual(exited.open[1]?.instance, nil, "an attempt begun with none running isn't tied to the last one seen")
    checkEqual(exited.evaluation(at: 26).state, .slow, "it counts while unbound")
    exited.record(.init(at: 30, instance: b, cpuSeconds: 1))
    checkEqual(exited.open[1]?.instance, b, "and belongs to the first one seen after")
    checkEqual(exited.evaluation(at: 31).since, 10, "its wait still from its start")
    exited.end(1, at: 40, succeeded: true)
    checkEqual(exited.evaluation(at: 41).state, .normal, "its success on B recovers")

    group("state: stuck stays stuck through idle gaps until a success or a replacement")
    var gap = State()
    gap.begin(1, kind: .vision, at: 0, instance: a)
    var gapCPU = 0.0
    feed(&gap, a, from: 0, to: 660, cpu: &gapCPU) { _ in true }
    checkEqual(gap.evaluation(at: 660).state, .stuck, "stuck: 11 minutes late, the service busy throughout")
    feed(&gap, a, from: 720, to: 1_500, cpu: &gapCPU) { _ in false }
    check(gap.busyReadings(of: a) < State.busyNeeded, "then an idle gap: busy in \(gap.busyReadings(of: a)) of the last 10 readings")
    checkEqual(gap.evaluation(at: 1_500).state, .stuck, "still stuck: an idle gap between big compiles is no recovery")
    var replacedGap = gap
    gap.end(1, at: 1_510, succeeded: true)
    checkEqual(gap.evaluation(at: 1_511).state, .normal, "its success recovers")
    replacedGap.record(.init(at: 1_520, instance: b, cpuSeconds: 0))
    checkEqual(replacedGap.evaluation(at: 1_521).state, .normal, "and so does a replacement (A's wait is stale)")

    group("state: 12-18 replayed with its gaps")
    replay1218()

    group("ps time forms")
    for (text, seconds) in [("0:01.58", 1.58), ("2882:32.40", 172_952.4), ("37:56", 2_276), ("05:50:02", 21_002),
                            ("09-05:50:02", 798_602), (" 144:33.48\n", 8_673.48)] {
        let parsed = NeuralEnginePSTime.seconds(text)
        check(parsed.map { abs($0 - seconds) < 1e-6 } == true, "ps time \(text.debugDescription) is \(seconds) s (got \(String(describing: parsed)))")
    }
    for bad in ["", "abc", "1:2:3:4", "12:60", "-5:00", "1:-2", "5", "0x10:00", "１2:00"] {
        check(NeuralEnginePSTime.seconds(bad) == nil, "ps time \(bad.debugDescription) is refused")
    }
}

/// Quick readings (2026-12-19): the service's own line says busy or idle within seconds of being shown. No rule counts them.
private func quickReadings() {
    group("state: two looks a few seconds apart decide the service's own line; stuck's readings stay a minute apart, untouched")
    for (share, expected) in [(0.9, NeuralEngineStatusReport.Service.busy(minutes: 0)), (0.02, .idle)] {
        var shown = State()
        shown.record(.init(at: 100, instance: a, cpuSeconds: 1_000))
        shown.glance(.init(at: 102, instance: a, cpuSeconds: 1_000 + 2 * share))
        checkEqual(shown.evaluation(at: 102).service, .notRead, "two looks 2 s apart: nothing to say yet")
        shown.glance(.init(at: 105, instance: a, cpuSeconds: 1_000 + 5 * share))
        checkEqual(shown.evaluation(at: 105).service, expected, "5 s apart, \(share) of a core: \(expected)")
        checkEqual(shown.evaluation(at: 105).readAt, 105, "read just now")
        shown.record(.init(at: 160, instance: a, cpuSeconds: 1_000 + 60 * share))
        checkEqual(shown.evaluation(at: 160).service, share > 0.5 ? .busy(minutes: 1) : .idle, "a minute apart: now for how long, too")
    }
    var other = State()
    other.record(.init(at: 0, instance: a, cpuSeconds: 1_000))
    other.begin(1, kind: .vision, at: 1, instance: a)
    other.glance(.init(at: 5, instance: b, cpuSeconds: 5))
    checkEqual(other.evaluation(at: 5).service, .notRead, "another instance: its first look says nothing")
    other.glance(.init(at: 10, instance: b, cpuSeconds: 10))
    checkEqual(other.evaluation(at: 10).service, .busy(minutes: 0), "its second one does, from its own CPU time")
    check(other.instance == a && other.open[1]?.instance == a && other.unproven.isEmpty, "but which instance runs is for the readings to say: nothing is stale")
    other.glance(.init(at: 15, instance: b, cpuSeconds: nil))
    checkEqual(other.evaluation(at: 15).service, .unreadable, "unreadable")
    other.glance(.init(at: 20, instance: nil, cpuSeconds: nil))
    checkEqual(other.evaluation(at: 20).service, .notRunning, "not running")
    checkEqual(other.evaluation(at: 20).running, false, "and Restart… goes with it")
    other.glance(.init(at: 25, instance: b, cpuSeconds: 11))
    other.glance(.init(at: 30, instance: b, cpuSeconds: 15))
    checkEqual(other.evaluation(at: 30).service, .busy(minutes: 0), "running again, and busy")
    other.stop(b, gone: true, at: 31)
    checkEqual(other.evaluation(at: 31).service, .notRead, "stopped by the person: what was seen of it is dropped")
    other.glance(.init(at: 29.5, instance: b, cpuSeconds: 14.6))
    other.glance(.init(at: 34, instance: b, cpuSeconds: 18))
    checkEqual(other.evaluation(at: 34).service, .notRead, "and looks that still name it say nothing")

    var paused = State()
    paused.record(.init(at: 0, instance: a, cpuSeconds: 0))
    paused.glance(.init(at: 5, instance: a, cpuSeconds: 5))
    paused.record(.init(at: 7_200, instance: a, cpuSeconds: 3_600))
    checkEqual(paused.evaluation(at: 7_200).service, .notRead, "Settings opened again two hours later: what the service did meanwhile says nothing about now")
    paused.glance(.init(at: 7_205, instance: a, cpuSeconds: 3_600))
    checkEqual(paused.evaluation(at: 7_205).service, .idle, "5 s later it is known")

    // The rules for stuck with and without quick readings between: busy in 6 of 10 readings is unknown, in 7 of 10 stuck, however
    // busy every quick one found it.
    for (idle, expected) in [(4, NeuralEngineStatusReport.State.unknown), (3, .stuck)] {
        var plain = State(), quick = State()
        plain.begin(1, kind: .vision, at: 0, instance: a)
        quick.begin(1, kind: .vision, at: 0, instance: a)
        var cpu = 0.0
        for minute in 0 ... 10 {
            let at = Double(minute) * 60
            cpu += minute == 0 || (minute - 1) % 10 < idle ? 1 : 58
            plain.record(.init(at: at, instance: a, cpuSeconds: cpu))
            quick.record(.init(at: at, instance: a, cpuSeconds: cpu))
            for second in stride(from: 5.0, through: 55, by: 5) { quick.glance(.init(at: at + second, instance: a, cpuSeconds: cpu + second)) }
            checkEqual(quick.evaluation(at: at + 59).state, plain.evaluation(at: at + 59).state, "minute \(minute): the same state with quick readings as without")
        }
        checkEqual(plain.evaluation(at: 660).state, expected, "busy in \(10 - idle) of 10 readings: \(expected)")
        checkEqual(quick.evaluation(at: 660).state, expected, "and no quick reading changes it")
        check(quick.readings == plain.readings && quick.busySince == plain.busySince && quick.busyReadings(of: a) == plain.busyReadings(of: a)
            && quick.stuckProven == plain.stuckProven, "nothing the rules read is different")
    }
    check(State.readingGap == 60 && State.window == 10 && State.busyNeeded == 7 && State.stuckAfter == 600 && State.longestPause == 180,
          "the rules' own numbers are as they were")
}

/// 12-18 (plan 3.2, 3.3): one compile at a time, 2.8–5.4 min each, short gaps and one 50-minute gap (readings every 60 s, so
/// every event below falls on a reading's minute); SkyCut's first compile
/// waited for the big one in progress (about 4 minutes) and then took a second. Waits under 10 minutes stay slow, never stuck;
/// a wait over two big compiles is stuck; every wait ends in a success, and only that makes it normal again.
private func replay1218() {
    var state = State()
    var cpu = 0.0
    // Busy in compiles [0, 300), [330, 650), [660, 980), then idle [980, 3980) (the 50-minute gap), then [3980, 4300).
    let busy: (Double) -> Bool = { t in (t < 300) || (t >= 330 && t < 650) || (t >= 660 && t < 980) || (t >= 3_980 && t < 4_300) }
    var states: [(Double, NeuralEngineStatusReport.State)] = []
    state.begin(1, kind: .vision, at: 60, instance: a)
    var time = 0.0
    while time <= 4_400 {
        state.record(.init(at: time, instance: a, cpuSeconds: cpu))
        if time == 300 { state.end(1, at: 301, succeeded: true) }      // returned once the big compile ended
        if time == 360 { state.begin(2, kind: .vision, at: 360, instance: a) }
        if time == 1_020 { state.end(2, at: 1_021, succeeded: true) }  // waited over two compiles, 11 minutes
        if time == 3_000 { state.begin(3, kind: .classifier, at: 3_000, instance: a) }
        if time == 3_060 { state.end(3, at: 3_061, succeeded: true) }  // in the gap: no wait at all
        if time == 4_020 { state.begin(4, kind: .vision, at: 4_020, instance: a) }
        if time == 4_320 { state.end(4, at: 4_321, succeeded: true) }
        cpu += busy(time) ? 58 : 2
        states.append((time + 30, state.evaluation(at: time + 30).state))
        time += 60
    }
    let first = states.filter { $0.0 > 75 && $0.0 < 300 }
    check(first.allSatisfy { $0.1 == .slow }, "a 4-minute wait for the big compile is slow throughout, never stuck")
    check(states.first { $0.0 == 330 }?.1 == .normal, "and normal once it succeeded")
    let second = states.filter { $0.0 >= 360 + 600 && $0.0 < 1_020 }
    check(!second.isEmpty && second.allSatisfy { $0.1 == .stuck }, "a wait over two compiles, busy readings: stuck after 10 minutes")
    check(states.filter { $0.0 > 375 && $0.0 < 960 }.allSatisfy { $0.1 == .slow }, "slow before its 10 minutes")
    check(states.filter { $0.0 > 1_021 && $0.0 < 4_035 }.allSatisfy { $0.1 == .normal },
          "normal from its success through the 50-minute gap (a classifier call there never waited)")
    let next = states.filter { $0.0 > 4_035 && $0.0 < 4_321 }
    check(!next.isEmpty && next.allSatisfy { $0.1 == .slow }, "the next wait in the next compile is slow")
    check(states.last?.1 == .normal, "and normal after it")
    check(!zip(states, states.dropFirst()).contains { $0.1 == .stuck && $1.1 == .normal && $1.0 < 1_021 },
          "stuck never turned normal without a success")
}
