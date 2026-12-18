import Foundation

// MARK: - The Neural Engine's status in the person's words (Neural Engine plan section 8.3)
//
// What it covers: what the Settings row, the pill and its popover say for a NeuralEngineStatusReport, in the app's language:
// SkyCut's line (working normally, or slow / unavailable for how long, and what), macOS's line (checking, not running, can't
// be read, idle, busy for how long), the restart's progress and outcome, the hint when the wait can't be pinned on the
// service. Apple's name for the engine (神经网络引擎 in Chinese); never the compile service's process name, osascript's text
// or an API's name (plan 8.3).
// What it doesn't: the values (NeuralEngineStatusReport), the views.

enum NeuralEngineWords {
    /// SkyCut's own line: never "working normally" outside the normal state, even when it can't say what waits.
    static func skyCut(_ report: NeuralEngineStatusReport, locale: Locale) -> String {
        guard report.state != .normal else { return L10n("Working normally") }
        let wait = duration(report.longestWait, locale: locale)
        let slow = report.state == .slow
        guard !report.unavailable.isEmpty else { return String(format: slow ? L10n("Slow for %@") : L10n("Unavailable for %@"), wait) }
        let format = slow ? L10n("Slow for %1$@: %2$@") : L10n("Unavailable for %1$@: %2$@")
        return String(format: format, wait, abilities(report.unavailable, locale: locale))
    }

    /// macOS's line, apart from SkyCut's.
    static func service(_ service: NeuralEngineStatusReport.Service, locale: Locale) -> String {
        switch service {
        case .notRead: return L10n("Checking…")
        case .notRunning: return L10n("Not running")
        case .unreadable: return L10n("Running; its activity can’t be read")
        case .idle: return L10n("Idle")
        case .busy(let minutes): return String(format: L10n("Busy for %@"), duration(Double(max(1, minutes)) * 60, locale: locale))
        }
    }

    /// When SkyCut waits but the service isn't proven busy (plan 6.2, unknown), said as far as the readings go: idle, not
    /// running, or SkyCut can't tell (not read yet, unreadable, or busy too rarely to be the cause).
    static func hint(_ report: NeuralEngineStatusReport) -> String? {
        guard report.state == .unknown else { return nil }
        switch report.service {
        case .idle: return L10n("The Neural Engine doesn’t look busy, so restarting it may not help.")
        case .notRunning: return L10n("There’s nothing to restart: the Neural Engine isn’t working on anything.")
        case .notRead, .unreadable, .busy: return L10n("SkyCut can’t tell whether the Neural Engine is the cause, so restarting it may not help.")
        }
    }

    /// The restart's progress or outcome; nil before any.
    static func restart(_ restart: NeuralEngineStatusReport.Restart) -> String? {
        switch restart {
        case .none: return nil
        case .waitingForPassword: return L10n("Waiting for the password…")
        case .stopped(let checking): return checking ? L10n("Restarted. Checking that it works…") : L10n("Restarted")
        case .stillEnding: return L10n("Stop sent; it’s still ending")
        case .cancelled: return L10n("Restart cancelled")
        case .targetGone: return L10n("Nothing was stopped: it had already ended or restarted")
        case .notVerified: return L10n("Nothing was stopped: SkyCut couldn’t make sure it was the Neural Engine")
        case .failed: return L10n("Couldn’t restart it")
        }
    }

    /// "Unavailable since 21:40: picture recognition".
    static func since(_ report: NeuralEngineStatusReport, locale: Locale) -> String? {
        guard let since = report.since, !report.unavailable.isEmpty else { return nil }
        let time = since.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        let format = report.state == .slow ? L10n("Slow since %1$@: %2$@") : L10n("Unavailable since %1$@: %2$@")
        return String(format: format, time, abilities(report.unavailable, locale: locale))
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
