import Foundation

// MARK: - The Neural Engine's status in the person's words (Neural Engine plan section 8.3)
//
// What it covers: what the Settings row, the pill and its popover say for a NeuralEngineStatusReport, in the app's language:
// the names of the two lines it keeps apart; SkyCut's line (working normally, or slow / unavailable and what, with SkyCut's
// longest wait apart: each ability may have waited less); the service's line (checking, not running, can't be read, idle, busy for
// how long: macOS's compile service only, never all of the Neural Engine's work); when the longest wait began (an attempt's start,
// not when an ability became unavailable); the restart's progress and outcome (it stops the service; only SkyCut's next success
// shows it helped); the hint when the wait can't be pinned on the service.
// That service is one for every app, and SkyCut can't tell for whom it works: no sentence says that the work is macOS's own. The
// button is called Restart…, but no sentence promises a restart: the click asks macOS for an administrator's permission to stop the
// service, and macOS starts it again when it needs it (both: checks/neural-engine-wiring.sh).
// Apple's name for the engine (神经网络引擎 in Chinese); never the compile service's process name, osascript's text or an API's
// name (plan 8.3).
// What it doesn't: the values (NeuralEngineStatusReport), the views.

enum NeuralEngineWords {
    /// The two lines' names, the same wherever they show.
    static var skyCutName: String { L10n("SkyCut’s recognition and voices") }
    static var serviceName: String { L10n("macOS service shared by all apps") }

    /// The service's line with its name, where there is no row to name it: the popover, get_status's hint.
    static func namedService(_ service: NeuralEngineStatusReport.Service, locale: Locale) -> String {
        String(format: L10n("%1$@: %2$@"), serviceName, self.service(service, locale: locale))
    }

    /// SkyCut's own line: never "working normally" outside the normal state, even when it can't say what waits; nor in it while a
    /// kind that had waited hasn't worked since (it names them), or can't be tried again at all.
    static func skyCut(_ report: NeuralEngineStatusReport, locale: Locale) -> String {
        guard report.state != .normal else {
            if report.noSlotLeft { return L10n("Quit and reopen SkyCut to try again.") }
            guard !report.unproven.isEmpty else { return L10n("Working normally") }
            return String(format: L10n("Not confirmed to work again yet (%@)"), abilities(report.unproven, locale: locale))
        }
        let wait = duration(report.longestWait, locale: locale)
        let slow = report.state == .slow
        guard !report.unavailable.isEmpty else {
            return String(format: slow ? L10n("Slow (longest wait %@)") : L10n("Unavailable (longest wait %@)"), wait)
        }
        let format = slow ? L10n("Slow: %1$@ (longest wait %2$@)") : L10n("Unavailable: %1$@ (longest wait %2$@)")
        return String(format: format, abilities(report.unavailable, locale: locale), wait)
    }

    /// The service's line, apart from SkyCut's. Seen busy over a few seconds only, it says so and no length.
    static func service(_ service: NeuralEngineStatusReport.Service, locale: Locale) -> String {
        switch service {
        case .notRead: return L10n("Checking…")
        case .notRunning: return L10n("Not running")
        case .unreadable: return L10n("Running; its activity can’t be read")
        case .idle: return L10n("Idle")
        case .busy(let minutes) where minutes < 1: return L10n("Busy")
        case .busy(let minutes): return String(format: L10n("Busy for %@"), duration(Double(minutes) * 60, locale: locale))
        }
    }

    /// When SkyCut waits but the service isn't proven busy (plan 6.2, unknown), or the AI asked with nothing to stop, said as far as
    /// the readings go: the service idle, not running, or SkyCut can't tell (not read yet, unreadable, or busy too rarely to be
    /// the cause). "This service": it always stands below the service's own line.
    static func hint(_ report: NeuralEngineStatusReport) -> String? {
        guard report.state == .unknown || (report.requestedByAI && !report.canRestart) else { return nil }
        switch report.service {
        case .idle: return L10n("This service looks idle, so stopping it may not help.")
        case .notRunning: return L10n("There’s nothing to stop now: this service isn’t running.")
        case .notRead, .unreadable, .busy: return L10n("SkyCut can’t tell whether it waits for this service, so stopping it may not help.")
        }
    }

    /// What helps when a kind of SkyCut's work can't be tried again at all; nil when it is SkyCut's own line already.
    static func reopen(_ report: NeuralEngineStatusReport) -> String? {
        report.noSlotLeft && report.state != .normal ? L10n("Quit and reopen SkyCut to try again.") : nil
    }

    /// The restart's progress or outcome; nil before any. Its progress has one line from the click to the outcome, true in each of its
    /// phases: SkyCut can't see macOS's password dialog. A restart stops the service (plan 8.1); whether SkyCut works again shows only
    /// at its next success, so the outcome says stopped, then checking.
    static func restart(_ restart: NeuralEngineStatusReport.Restart) -> String? {
        switch restart {
        case .none: return nil
        case .inProgress: return L10n("Restart request in progress…")
        case .stopped(let checking): return checking ? L10n("Stopped. Checking whether SkyCut’s next try works…") : L10n("Stopped")
        case .stillEnding: return L10n("Stop sent; it’s still ending")
        case .cancelled: return L10n("Restart cancelled")
        case .cannotTell: return L10n("SkyCut can’t tell whether it was stopped")
        case .targetGone: return L10n("Nothing was stopped: it had already ended or restarted")
        case .notVerified: return L10n("Nothing was stopped: SkyCut couldn’t confirm it was the right process")
        case .failed: return L10n("Couldn’t stop it")
        }
    }

    /// "Longest wait began at 21:40": when SkyCut's longest wait began, not when any ability became unavailable.
    static func since(_ report: NeuralEngineStatusReport, locale: Locale) -> String? {
        guard report.state != .normal, let since = report.since else { return nil }
        return String(format: L10n("Longest wait began at %@"),
                      since.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)))
    }

    /// "picture recognition and sound labels".
    static func abilities(_ abilities: [NeuralEngineStatusReport.Ability], locale: Locale) -> String {
        abilities.map { ability -> String in
            switch ability {
            case .pictureRecognition: return L10n("picture recognition")
            case .soundLabels: return L10n("sound labels")
            case .voices: return L10n("SkyCut’s own voices")
            }
        }.formatted(.list(type: .and).locale(locale))
    }

    /// Seconds under a minute ("16 sec"), then whole minutes, never rounded up, with hours from an hour on ("2 hr, 5 min").
    static func duration(_ seconds: Double, locale: Locale) -> String {
        let whole = max(1, Int(seconds.isFinite ? seconds : 0))
        guard whole >= 60 else { return Duration.seconds(whole).formatted(.units(allowed: [.seconds], width: .abbreviated).locale(locale)) }
        return Duration.seconds(whole / 60 * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2).locale(locale))
    }
}
