import Foundation
import SrtFlowMCPKit

// MARK: - The AI asks the person to restart the Neural Engine: set_settings restart_neural_engine=true (plan 8.2, decision 4)
//
// What it covers: the AI only asks. The field goes alone (with any other field the call is refused and nothing is written; the
// router checks that before choosing a line and then runs it on no line, so a look waiting in the session's line can't hold it).
// While SkyCut is slow, stuck or unknown it shows the pill (NeuralEngineMonitor.aiRequested) and answers `waiting_for_user`
// with what to tell the person and a `next_step` (don't call again; get_status's neural_engine has the outcome); asking again
// while that is pending gets the same answer. What to tell the person follows the report the pill is drawn from: Restart… only
// while the service runs; else that there is nothing to stop now, and that the button offers it once there is; before the first
// look at the service, only that nobody has looked yet. While a request is in progress, nothing new: macOS's password only as a
// condition, since SkyCut isn't told when its dialog is up. In normal times it is refused with why. No answer promises a restart:
// the click asks macOS for an administrator's permission to stop the service, and macOS starts it again when it needs it; of an
// earlier click it says only the outcome recorded, under get_status's name for it. The same in both permission modes, with no
// confirm_token: only the person's click does anything (NeuralEngineRestartButton).
// What it doesn't: restarting (NeuralEngineRestart), the status (NeuralEngineStatusJSON), the other settings (AISettingsTools).

@MainActor
enum NeuralEngineRequest {
    nonisolated static let field = "restart_neural_engine"

    /// The arguments ask for the request (the field is there, whatever its value).
    nonisolated static func asks(_ arguments: AIToolArguments) -> Bool { arguments.has(field) }

    /// Why a set_settings call carrying the field can't go on as it is (another field beside it); nil: it goes alone.
    nonisolated static func refusal(_ arguments: AIToolArguments) -> AIToolError? {
        guard asks(arguments) else { return nil }
        let others = arguments.others(than: [field])
        guard !others.isEmpty else { return nil }
        return AIToolError("\(field) goes alone: send it in a call of its own, then the other settings (\(others.joined(separator: ", "))). Nothing was changed.",
                           details: ["status": "invalid_parameter", "parameter": .string(field), "retryable": false])
    }

    static func answer(_ arguments: AIToolArguments) throws -> AIToolResult {
        try answer(arguments, monitor: .shared)
    }

    static func answer(_ arguments: AIToolArguments, monitor: NeuralEngineMonitor) throws -> AIToolResult {
        if let refusal = refusal(arguments) { throw refusal }
        guard try arguments.bool(field) == true else {
            throw AIToolError("\(field)=true shows the user a Restart… button for the Neural Engine; false does nothing.")
        }
        monitor.refresh()
        guard monitor.report.state != .normal else {
            throw AIToolError(refused(monitor.report),
                              details: ["status": "not_needed", "neural_engine": NeuralEngineStatusJSON.current(), "retryable": false])
        }
        let pending = monitor.report.requestedByAI, underway = monitor.report.restartUnderway
        if !underway { monitor.aiRequested() }
        return .ok([
            "requested": .bool(!underway),
            "already_requested": .bool(pending),
            "waiting_for_user": .string(waiting(monitor.report)),
            "next_step": .string("Don't call this again: get_status neural_engine says what came of the user's click (restart.state) and "
                + "whether there is anything to stop (service.running)."),
            "neural_engine": NeuralEngineStatusJSON.current()
        ])
    }

    /// Why there is nothing to ask for while nothing of SkyCut's waits.
    private static func refused(_ report: NeuralEngineStatusReport) -> String {
        if report.noSlotLeft { return reopen }
        if !report.unproven.isEmpty {
            let outcome = report.restart == .none ? "" : " (restart.state: \(NeuralEngineStatusJSON.restartState(report.restart)))"
            return "Nothing of SkyCut's waits for the Neural Engine now: what it had waited for has ended or been replaced since\(outcome), "
                + "so there is nothing to ask for. Repeat the look, listen or voice line that said 'not checked': it shows whether SkyCut "
                + "works again."
        }
        return "SkyCut's Neural Engine work is working normally, so there is nothing to ask for. If a look or listen said "
            + "'not checked', read get_status neural_engine first."
    }

    private static let reopen = "Some of SkyCut's earlier Neural Engine work never came back and still holds its place, so "
        + "Restart… can't help it. Tell the user once: save, then quit and reopen SkyCut."

    /// What to tell the person, never to click what isn't there.
    private static func waiting(_ report: NeuralEngineStatusReport) -> String {
        if report.restart == .inProgress {
            return "The user has already clicked Restart…, and that request is still in progress. Tell them once: if macOS asks for an "
                + "administrator's password, entering it lets SkyCut stop the macOS service it may be waiting for (all apps share it), and "
                + "macOS starts that again when it needs it; Cancel in macOS's dialog ends the request."
        }
        if report.restart == .stillEnding {
            return "The user has already approved it: the stop was sent, and macOS is still ending that service. Nothing to click: "
                + "try SkyCut's work again in a minute."
        }
        guard report.canRestart else {
            // No look at the service has come back yet: nothing is known of it, least of all that it isn't running.
            guard report.serviceRunning != nil else {
                let unread = "SkyCut hasn't had a look yet at the macOS service it may be waiting for (all apps share it), so it can't say "
                    + "whether there is anything to stop. "
                if report.noSlotLeft { return unread + reopen }
                return unread + "Read get_status neural_engine again in a few seconds, before you tell the user anything: once "
                    + "service.running is true, the Neural Engine button now in SkyCut's toolbar offers Restart…. Never suggest "
                    + "Terminal commands."
            }
            let nothing = "There is nothing to stop right now: the macOS service that SkyCut may be waiting for (all apps share it) "
                + "isn't running. "
            if report.noSlotLeft { return nothing + reopen }
            return nothing + "Repeat the look, listen or voice line first: with nothing to wait for it may work now. Tell the user "
                + "once: SkyCut's toolbar now shows a Neural Engine button that says what SkyCut can't do, and it offers Restart… "
                + "if macOS runs that service again. Never suggest Terminal commands."
        }
        return "SkyCut now shows a Neural Engine button in its toolbar. Tell the user once: clicking it and then Restart… asks "
            + "macOS for an administrator's permission to stop the macOS service that SkyCut may be waiting for; all apps share it, so it "
            + "may be working for macOS or another app, and macOS starts it again when it needs it. SkyCut's picture recognition, sound "
            + "labels or voices may then work again. Never suggest Terminal commands."
    }
}
