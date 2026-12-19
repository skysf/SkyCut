import AppKit
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// SkyCut never waits on a busy Neural Engine compile service, shows it, and lets the person restart it
// (docs/plans/2026-12-18-neural-engine-status.md section 9). Real App objects, no stuck service needed: every path runs on
// injected clocks, fake services and work that never answers. A CI runner has no stuck service, so nothing here may depend on one.
// - StateChecks: NeuralEngineState's rules (slow, stuck, unknown; recovery only by a current-instance success; stale attempts;
//   12-18 replayed with its gaps; one reading; attempts begun with no instance; `ps` time forms).
// - ServiceChecks: finding the service and reading `ps` on this Mac, read only (no signal, ever); the remembered lookup.
// - ReportChecks: get_status / get_settings' `neural_engine` from one report, and the words in the App's language.
// - MonitorChecks: readings only while something is late or Settings shows the row; nothing at launch; the report follows.
// - WorkChecks: NeuralWork's one reply (completion, deadline, cancellation, the stop flag), slots, dropped queued work.
// - DeadlineChecks: the deadline and the stop flag read again before work starts and when it returns, whatever the timers do.
// - IsolationChecks and PromptReplyChecks: the bug's regression guard and its two reverse tests (Vision back on analysis;
//   no deadline): hung Vision holds only its own slots, listen's words only their own lines, and every look, subject focus and
//   listen describe still answers, each from fresh capacity.
// - ChildChecks: the children it starts end for certain (SIGTERM, then SIGKILL), with their output within a bound.
// - RestartChecks: the restart against a recorder in place of its script (the values it gets, every outcome, a wait for the password
//   that SkyCut neither ends nor waits for, quitting under it, what SkyCut can't tell). RestartScriptChecks: the script's text, its
//   values never becoming source nor SkyCut's environment changing it (harmless scripts, the same call), the root script failing
//   closed as the user. Never the real runner, a password dialog, or a signal to anything but the checks' own processes.
// - RecoveryChecks: after a replacement or a stop, old attempts block nothing and prove nothing.
// - UnreadFrameChecks: looks, text_scan, subject focus, black bars and inspect_video on a damaged file conclude nothing from the
//   frames they couldn't read, and none of them hangs on it.
// - RequestChecks: set_settings restart_neural_engine=true through the real router: alone or refused, on no line, coalesced,
//   only in slow / stuck / unknown, both permission modes alike.
@main enum NeuralEngineChecks {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        let domain = Bundle.main.bundleIdentifier ?? ""
        guard domain.hasPrefix("com.srtflow.SrtFlow.neuralenginecheck.") else { fatalError("Neural Engine checks require the isolated test bundle") }
        if let index = CommandLine.arguments.firstIndex(of: quitWhileWaitingArgument) { quitWhileWaiting(CommandLine.arguments[index + 1]) }
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        setbuf(stdout, nil)
        _ = NSApplication.shared
        runStateChecks()
        runServiceChecks()
        runReportChecks()
        let work = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_NEURAL_ENGINE_CHECK_DIR"]!).standardizedFileURL
        await runReportToolChecks(work)
        await runMonitorChecks()
        await runWorkChecks()
        await runDeadlineChecks()
        await runIsolationChecks()
        await runWordsLaneChecks(work)
        do {
            try await runPromptReplyChecks(work)
        } catch {
            check(false, "the prompt-reply checks stopped: \(error)")
        }
        await runChildChecks()
        await runRestartChecks()
        await runRecoveryChecks()
        await runRequestChecks()
        runRefusalChecks()
        runUnreadServiceChecks()
        do {
            try await runUnreadFrameChecks(work)
        } catch {
            check(false, "the unread-frame checks stopped: \(error)")
        }
        if NeuralCheckLog.failures > 0 {
            print("FAIL: \(NeuralCheckLog.failures) Neural Engine checks")
            UserDefaults.standard.removePersistentDomain(forName: domain)
            exit(1)
        }
        print("PASS: Neural Engine: \(NeuralCheckLog.passes) checks (state rules, the service read as the user, the report, the "
            + "monitor, NeuralWork's replies and slots, isolation from analysis, prompt replies with coverage, the restart against a "
            + "recorder, the AI's request)")
    }
}

enum NeuralCheckLog {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0
    static let lock = NSLock()
}

func check(_ condition: Bool, _ message: String, line: Int = #line) {
    NeuralCheckLog.lock.withLock {
        if condition { NeuralCheckLog.passes += 1 } else { NeuralCheckLog.failures += 1 }
    }
    if !condition { print("FAIL (line \(line)): \(message)") }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, line: Int = #line) {
    check(actual == expected, "\(message): expected \(expected), got \(actual)", line: line)
}

func group(_ name: String) { print("==> \(name)") }

/// An uptime clock a check moves by hand.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double

    init(_ start: Double = 1_000) { value = start }

    var now: Double { lock.withLock { value } }
    func advance(_ seconds: Double) { lock.withLock { value += seconds } }
    func set(_ seconds: Double) { lock.withLock { value = seconds } }
    var reading: @Sendable () -> Double { { [self] in now } }
}
