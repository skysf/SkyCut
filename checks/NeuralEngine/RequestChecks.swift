import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// The AI's request (plan 8.2, decision 4): set_settings restart_neural_engine=true, through the real router. Alone or refused
// (nothing written); answered on no line even while a look holds the session's line; coalesced; waiting_for_user in slow /
// stuck / unknown, refused in normal times; the same in both permission modes, with no confirm_token. It only shows the pill:
// nothing restarts.

@MainActor private func route(_ router: AIToolRouter, _ arguments: JSONValue) async -> JSONValue {
    let request = MCPBridge.Request(tool: "set_settings", arguments: arguments, client: "NeuralEngineCheck", session: "neural-request")
    return await router.routeValidated(request, tool: .setSettings, begin: { true }).result
}

private func payload(_ result: JSONValue) -> JSONValue? {
    let text = result["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
    return try? JSONValue.decode(Data(text.utf8))
}

private func failed(_ result: JSONValue) -> Bool { result["isError"]?.boolValue == true }

/// A word of restarting that is neither the button's name ("Restart…") nor get_status's field: no answer may promise a restart. The
/// click asks macOS for permission to stop the service, and macOS starts it again when it needs it (CXNE4 finding 3).
private func promisesRestart(_ text: String) -> Bool {
    text.replacingOccurrences(of: "Restart…", with: "").replacingOccurrences(of: "restart.state", with: "")
        .range(of: "restart", options: .caseInsensitive) != nil
}

@MainActor func runRequestChecks() async {
    group("request: set_settings restart_neural_engine=true only asks, alone, on no line")
    let monitor = NeuralEngineMonitor.shared
    let lines = AICallLines()
    let router = AIToolRouter(lines: lines)
    let theme = AppThemeStore.shared.theme
    let mode = AIAccessStore.shared.mode

    // Normal times: refused with why, nothing shown.
    let normal = await route(router, ["restart_neural_engine": true])
    check(failed(normal) && (payload(normal)?["status"]?.stringValue == "not_needed"), "normal: refused as not needed (\(normal))")
    check(!monitor.showsPill, "and no pill")
    let slots = monitor.slotsGone
    monitor.slotsGone = { true }
    let held = await route(router, ["restart_neural_engine": true])
    check(failed(held) && "\(held)".contains("quit and reopen SkyCut") && !"\(held)".contains("Repeat the look"),
          "nothing waiting but no slot left: told that only reopening SkyCut helps, not to try again (\(held))")
    monitor.slotsGone = slots
    monitor.refresh()

    // The service as this check says it is (never the real one): running at first.
    let service = InstanceBox()
    service.value = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    let reader = monitor.reader, clock = NeuralEngineLedger.shared.clock
    monitor.reader = { .init(at: clock(), instance: service.value, cpuSeconds: service.value == nil ? nil : clock()) }
    defer { monitor.reader = reader }

    // Make SkyCut wait: a Vision attempt past a shortened soft deadline on the real ledger.
    let saved = NeuralEngineState.Kind.softDeadlines
    NeuralEngineState.Kind.softDeadlines[.vision] = 0.1
    defer { NeuralEngineState.Kind.softDeadlines = saved }
    let attempt = NeuralEngineLedger.shared.begin(.vision, instance: nil)
    check(await eventually(3) { monitor.refresh(); return monitor.report.state == .slow }, "SkyCut is slow")
    check(await eventually(3) { monitor.report.canRestart }, "and the service runs: both places offer Restart…")

    let mixed = await route(router, ["restart_neural_engine": true, "theme": theme == .forest ? "classic" : "forest"])
    check(failed(mixed) && "\(mixed)".contains("goes alone"), "with another field: refused (\(mixed))")
    checkEqual(AppThemeStore.shared.theme, theme, "and nothing written")
    check(!monitor.showsPill, "and no pill")

    // A look holding the session's line can't hold the request: it runs on no line.
    let holder = lines.join(["session:neural-request"], tool: "look", session: "neural-request", client: "NeuralEngineCheck")
    await lines.waitForTurn(holder)
    final class Box: @unchecked Sendable { var answer: JSONValue? }
    let box = Box()
    Task { @MainActor in box.answer = await route(router, ["restart_neural_engine": true]) }
    check(await eventually(3) { box.answer != nil }, "answered while a look holds the session's line")
    let asked = box.answer.flatMap(payload)
    check(asked?["waiting_for_user"]?.stringValue?.isEmpty == false, "waiting_for_user says what to tell the user")
    check(asked?["next_step"]?.stringValue?.contains("Don't call this again") == true, "next_step: don't call again")
    let words = asked?["waiting_for_user"]?.stringValue ?? "", next = asked?["next_step"]?.stringValue ?? ""
    check(words.contains("permission to stop") && words.contains("starts it again when it needs it") && words.contains("may then work"),
          "it says what the click does: it asks macOS for permission to stop the service, and macOS starts it again when it needs it (\(words))")
    check(words.contains("all apps share it"), "and that the service is every app's, not macOS's own work (\(words))")
    check(!promisesRestart(words) && !promisesRestart(next), "and promises no restart (\(words) | \(next))")
    checkEqual(asked?["already_requested"]?.boolValue, false, "the first request")
    check(asked?["confirm_token"] == nil && asked?["needs_confirmation"] == nil, "no confirmation, no token: it only asks")
    check(monitor.showsPill && monitor.report.requestedByAI, "the pill shows, passive")
    let other = Box()
    Task { @MainActor in other.answer = await route(router, ["theme": .string(theme.rawValue)]) }
    try? await Task.sleep(for: .milliseconds(200))
    check(other.answer == nil, "another setting still waits its turn in the session's line")
    holder.letGo()
    check(await eventually(3) { other.answer != nil }, "and goes once the line is free")

    let again = payload(await route(router, ["restart_neural_engine": true]))
    checkEqual(again?["already_requested"]?.boolValue, true, "a repeat while pending: the same answer, coalesced")
    checkEqual(again?["waiting_for_user"], asked?["waiting_for_user"], "with the same words")

    // Both permission modes alike.
    for access in [AIAccessMode.full, .ask] {
        AIAccessStore.shared.setMode(access)
        let answer = payload(await route(router, ["restart_neural_engine": true]))
        check(answer?["waiting_for_user"] != nil && answer?["needs_confirmation"] == nil, "\(access.rawValue): the same request, no confirmation")
    }
    AIAccessStore.shared.setMode(mode)

    // The answer promises only a button that is there: with the service not running, and while a restart is already underway.
    monitor.later()
    service.value = nil
    monitor.reader().map(NeuralEngineLedger.shared.record)
    monitor.refresh()
    check(!monitor.report.canRestart, "the service stopped running: no Restart… anywhere")
    let nothing = payload(await route(router, ["restart_neural_engine": true]))
    let nothingToDo = nothing?["waiting_for_user"]?.stringValue ?? ""
    check(nothingToDo.contains("nothing to stop") && !nothingToDo.contains("clicking it") && !promisesRestart(nothingToDo),
          "the AI is told there is nothing to stop now, not to send the user to a button that isn't there (\(nothingToDo))")
    check(nothingToDo.contains("Repeat the look"), "but to try again first: there is nothing left to wait for")
    check(monitor.showsPill, "the request still shows the button (plan 8.2): its panel says the same and offers Restart… once it can")
    monitor.slotsGone = { true }
    let full = payload(await route(router, ["restart_neural_engine": true]))?["waiting_for_user"]?.stringValue ?? ""
    check(full.contains("quit and reopen SkyCut") && !full.contains("Repeat the look") && !promisesRestart(full),
          "nor to try again with no slot left (\(full))")
    monitor.slotsGone = slots
    monitor.later()
    service.value = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
    monitor.reader().map(NeuralEngineLedger.shared.record)
    monitor.restartChanged(.inProgress, detail: nil)   // the person clicked Restart… in Settings
    let underway = payload(await route(router, ["restart_neural_engine": true]))
    let already = underway?["waiting_for_user"]?.stringValue ?? ""
    check(already.contains("already clicked") && already.contains("still in progress") && !already.contains("clicking it"),
          "from the click to the outcome, the AI is told that the request is in progress (\(already))")
    check(already.contains("if macOS asks for an administrator's password") && !already.contains("is asking"),
          "macOS's password only as a condition: SkyCut doesn't know whether its dialog is up (\(already))")
    check(already.contains("Cancel in macOS's dialog") && !already.contains("leaves it as it is") && !promisesRestart(already),
          "Cancel is macOS's, with nothing promised about it (the password may be in already), nor a restart (\(already))")
    checkEqual(underway?["neural_engine"]?["restart"]?["state"]?.stringValue, "in_progress", "get_status says it the same way")
    checkEqual(underway?["requested"]?.boolValue, false, "and nothing new is asked for")
    check(!monitor.showsPill && !monitor.report.requestedByAI, "nor shown")
    monitor.restartChanged(.none, detail: nil)

    let off = await route(router, ["restart_neural_engine": false])
    check(failed(off) && !promisesRestart("\(off)".replacingOccurrences(of: "restart_neural_engine", with: "")),
          "restart_neural_engine=false does nothing and says so, with no word of a restart (\(off))")
    check(!NeuralEngineRestart.shared.isRunning, "nothing was restarted: no script was called")

    monitor.later()
    check(!monitor.showsPill && !monitor.report.requestedByAI, "Later hides the pill and drops the request")
    NeuralEngineLedger.shared.end(attempt, succeeded: true)
    monitor.refresh()
    checkEqual(monitor.report.state, .normal, "the attempt's success: normal again")
}

/// What the AI is told of the service is what a look at it found; before one came back, only that (CXNE5 finding 3).
@MainActor func runUnreadServiceChecks() {
    group("request: before the service was looked at, the AI is told so, never that there is nothing to stop")
    for (read, full) in [(false, false), (false, true), (true, false), (true, true)] {
        let clock = ManualClock(), ledger = NeuralEngineLedger(clock: clock.reading)
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { nil })
        monitor.slotsGone = { full }
        _ = ledger.begin(.vision, instance: nil)
        clock.advance(20)
        if read { ledger.record(.init(at: clock.now, instance: nil, cpuSeconds: nil)) }
        let answer = try? NeuralEngineRequest.answer(AIToolArguments(["restart_neural_engine": true]), monitor: monitor)
        let said = answer?.payload["waiting_for_user"]?.stringValue ?? "", name = "\(read ? "seen not running" : "not looked at yet")\(full ? ", no slot left" : "")"
        let nothing = said.contains("nothing to stop") || said.contains("isn't running") || said.contains("nothing to wait for")
        checkEqual(nothing, read, "\(name): nothing to stop only once a look has found it so (\(said))")
        checkEqual(said.contains("hasn't had a look yet"), !read, "\(name): else that SkyCut hasn't looked yet")
        checkEqual(said.contains("again in a few seconds"), !read && !full, "\(name): and to ask get_status again in a few seconds")
        checkEqual(said.contains("quit and reopen SkyCut"), full, "\(name): reopening SkyCut only with no slot left")
        check(!said.contains("clicking it") && !promisesRestart(said) && monitor.showsPill, "\(name): no click on what isn't there, no promise; the pill shows")
    }
}

/// Nothing waits any more, but picture recognition hasn't worked since: the refusal says what became of it only as far as the
/// recorded outcome proves it, never that a restart did it (CXNE3 finding C).
@MainActor func runRefusalChecks() {
    group("request: refused while nothing waits, with the restart's recorded outcome and no more")
    let outcomes: [NeuralEngineStatusReport.Restart] = [.none, .stopped(checking: true), .cancelled, .cannotTell, .targetGone, .notVerified, .failed]
    for outcome in outcomes {
        let clock = ManualClock(), ledger = NeuralEngineLedger(clock: clock.reading)
        let instance = NeuralEngineState.Instance(pid: 4242, started: 1_766_000_000)
        let monitor = NeuralEngineMonitor(ledger: ledger, reader: { .init(at: clock.now, instance: nil, cpuSeconds: nil) })
        monitor.slotsGone = { false }
        _ = ledger.begin(.vision, instance: instance)
        clock.advance(20)
        monitor.refresh()
        ledger.stop(instance, gone: true)   // gone, whoever ended it
        monitor.restartChanged(outcome, detail: nil)
        let name = NeuralEngineStatusJSON.restartState(outcome)
        check(monitor.report.state == .normal && monitor.report.unproven == [.pictureRecognition], "\(name): nothing waits, and pictures weren't recognised since")
        var said = ""
        do { _ = try NeuralEngineRequest.answer(AIToolArguments(["restart_neural_engine": true]), monitor: monitor) } catch {
            said = (error as? AIToolError)?.message ?? "\(error)"
        }
        check(said.contains("nothing to ask for") && said.contains("Repeat the look"), "\(name): refused, with what to do instead (\(said))")
        check(!promisesRestart(said), "\(name): never says that anything was restarted (\(said))")
        check(outcome == .none ? !said.contains("restart.state") : said.contains("restart.state: \(name)"),
              "\(name): what came of the click, as get_status names it (\(said))")
    }
}
