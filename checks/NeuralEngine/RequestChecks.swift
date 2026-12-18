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

    // Make SkyCut wait: a Vision attempt past a shortened soft deadline on the real ledger.
    let saved = NeuralEngineState.Kind.softDeadlines
    NeuralEngineState.Kind.softDeadlines[.vision] = 0.1
    defer { NeuralEngineState.Kind.softDeadlines = saved }
    let attempt = NeuralEngineLedger.shared.begin(.vision, instance: nil)
    check(await eventually(3) { monitor.refresh(); return monitor.report.state == .slow }, "SkyCut is slow")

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

    let off = await route(router, ["restart_neural_engine": false])
    check(failed(off), "restart_neural_engine=false does nothing and says so")
    check(!NeuralEngineRestart.shared.isRunning, "nothing was restarted: no child started")

    monitor.later()
    check(!monitor.showsPill && !monitor.report.requestedByAI, "Later hides the pill and drops the request")
    NeuralEngineLedger.shared.end(attempt, succeeded: true)
    monitor.refresh()
    checkEqual(monitor.report.state, .normal, "the attempt's success: normal again")
}
