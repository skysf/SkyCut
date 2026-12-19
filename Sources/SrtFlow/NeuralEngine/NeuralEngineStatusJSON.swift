import Foundation
import SrtFlowMCPKit

// MARK: - get_status's and get_settings' `neural_engine` (Neural Engine plan section 8.2)
//
// What it covers: the one NeuralEngineStatusReport as the AI reads it, beside `motion_rendering` and read the same way (the
// monitor's last report: never a probe, a reading or a job). In normal times with no restart, no request and nothing unproven
// only {"state": "normal"}; else `state`, `since`, `available` (whether this Mac has a Neural Engine at all, not its health),
// `skycut` {`unavailable` abilities, `longest_wait_seconds`, `unproven` abilities: they had waited and haven't worked since} and
// apart from it `service` {`running`, `busy_minutes` (its current
// busy stretch), `read_seconds_ago`}, `restart` {`state`, `at`, `detail`}, whether the AI asked, and a `hint` in the App's language that
// can be passed on to the person as it is. SkyCut's delay and macOS's activity stay apart (plan 6.2).
// What it doesn't: making the report (NeuralEngineMonitor), the request (NeuralEngineRequest), the words (NeuralEngineWords).

enum NeuralEngineStatusJSON {
    @MainActor
    static func current() -> JSONValue {
        let monitor = NeuralEngineMonitor.shared
        monitor.refresh()
        return json(monitor.report, readSecondsAgo: monitor.secondsSinceReading(),
                    locale: AppLanguageStore.shared.language.locale ?? Locale.current)
    }

    static func json(_ report: NeuralEngineStatusReport, readSecondsAgo: Double?, locale: Locale) -> JSONValue {
        guard report.state != .normal || report.restart != .none || report.requestedByAI || report.noSlotLeft || !report.unproven.isEmpty else {
            return ["state": "normal"]
        }
        var skycut: [String: JSONValue] = [
            "unavailable": .array(report.unavailable.map { .string($0.rawValue) }),
            "longest_wait_seconds": .number(Double(Int(report.longestWait)))
        ]
        if !report.unproven.isEmpty { skycut["unproven"] = .array(report.unproven.map { .string($0.rawValue) }) }
        var object: [String: JSONValue] = [
            "state": .string(report.state.rawValue),
            "skycut": .object(skycut),
            "service": [
                "running": report.serviceRunning.map(JSONValue.bool) ?? .null,
                "busy_minutes": busyMinutes(report.service).map { .number(Double($0)) } ?? .null,
                "read_seconds_ago": readSecondsAgo.map { .number(Double(Int($0))) } ?? .null
            ],
            "restart": restart(report),
            "hint": .string(hint(report, locale: locale))
        ]
        if let since = report.since { object["since"] = .string(iso(since)) }
        if let available = report.available { object["available"] = .bool(available) }
        if report.requestedByAI { object["restart_requested"] = true }
        if report.noSlotLeft { object["no_slot_left"] = true }
        return .object(object)
    }

    /// What to tell the person, in the App's language: SkyCut's line, then the service's line and why a restart may not help when the
    /// wait can't be pinned on it, then what a restart did.
    static func hint(_ report: NeuralEngineStatusReport, locale: Locale) -> String {
        let outcome = NeuralEngineWords.restart(report.restart)
        // What isn't confirmed yet goes without saying only before the outcome that says SkyCut's next try is being watched.
        let said = report.state == .normal && !report.unproven.isEmpty && !report.noSlotLeft && report.restart == .stopped(checking: true)
        var lines = said ? [] : [NeuralEngineWords.skyCut(report, locale: locale)]
        if let hint = NeuralEngineWords.hint(report) { lines += [NeuralEngineWords.namedService(report.service, locale: locale), hint] }
        if let outcome { lines.append(outcome) }
        if let reopen = NeuralEngineWords.reopen(report) { lines.append(reopen) }
        return lines.joined(separator: " ")
    }

    private static func restart(_ report: NeuralEngineStatusReport) -> JSONValue {
        var object: [String: JSONValue] = ["state": .string(restartState(report.restart))]
        if let at = report.restartAt { object["at"] = .string(iso(at)) }
        if let detail = report.restartDetail { object["detail"] = .string(detail) }
        return .object(object)
    }

    static func restartState(_ restart: NeuralEngineStatusReport.Restart) -> String {
        switch restart {
        case .none: return "none"
        case .waitingForPassword: return "waiting_for_password"
        case .stopped(let checking): return checking ? "stopped_checking" : "stopped"
        case .stillEnding: return "still_ending"
        case .cancelled: return "cancelled"
        case .cannotTell: return "cannot_tell"
        case .targetGone: return "target_gone"
        case .notVerified: return "not_verified"
        case .failed: return "failed"
        }
    }

    private static func busyMinutes(_ service: NeuralEngineStatusReport.Service) -> Int? {
        if case .busy(let minutes) = service { return minutes }
        return nil
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
