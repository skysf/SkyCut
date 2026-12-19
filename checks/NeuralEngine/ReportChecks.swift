import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// get_status / get_settings' `neural_engine` (plan 8.2) from one NeuralEngineStatusReport, and the words it carries.

@MainActor func runReportChecks() {
    group("report: get_status's neural_engine, read from one report")
    let english = Locale(identifier: "en")
    let normal = NeuralEngineStatusJSON.json(NeuralEngineStatusReport(), readSecondsAgo: nil, locale: english)
    checkEqual(normal, ["state": "normal"], "normal times: only the state")

    var stuck = NeuralEngineStatusReport()
    stuck.state = .stuck
    stuck.since = Date(timeIntervalSince1970: 1_766_090_000)
    stuck.unavailable = [.pictureRecognition, .soundLabels]
    stuck.longestWait = 754.6
    stuck.service = .busy(minutes: 125)
    stuck.serviceRunning = true
    stuck.available = true
    let full = NeuralEngineStatusJSON.json(stuck, readSecondsAgo: 12.7, locale: english)
    checkEqual(full["state"]?.stringValue, "stuck", "the state")
    checkEqual(full["since"]?.stringValue, "2025-12-18T20:33:20Z", "since, as an ISO 8601 time")
    checkEqual(full["available"]?.boolValue, true, "whether this Mac has a Neural Engine")
    checkEqual(full["skycut"]?["unavailable"]?.arrayValue?.compactMap(\.stringValue), ["picture_recognition", "sound_labels"],
               "SkyCut's unavailable abilities")
    checkEqual(full["skycut"]?["longest_wait_seconds"]?.doubleValue, 754, "its longest wait in whole seconds")
    checkEqual(full["service"]?["running"]?.boolValue, true, "apart from it, the service: running")
    checkEqual(full["service"]?["busy_minutes"]?.doubleValue, 125, "busy minutes")
    checkEqual(full["service"]?["read_seconds_ago"]?.doubleValue, 12, "read seconds ago")
    checkEqual(full["restart"]?["state"]?.stringValue, "none", "no restart yet")
    let hint = full["hint"]?.stringValue ?? ""
    check(hint.contains("picture recognition") && hint.contains("12 min"), "a hint the AI can pass on (\(hint))")
    for word in ["ANECompilerService", "osascript", "Vision", "CoreML", "SoundAnalysis", "aned"] {
        check(!hint.contains(word), "the hint never names \(word)")
    }

    var unknown = stuck
    unknown.state = .unknown
    unknown.service = .idle
    let idle = NeuralEngineStatusJSON.json(unknown, readSecondsAgo: 3, locale: english)
    check(idle["service"]?["busy_minutes"] == .null, "an idle service has no busy minutes")
    check(idle["hint"]?.stringValue?.contains("may not help") == true, "unknown: the hint says a restart may not help")

    var restarted = NeuralEngineStatusReport()
    restarted.restart = .stopped(checking: true)
    restarted.restartAt = Date(timeIntervalSince1970: 1_766_090_100)
    restarted.restartDetail = "exit 0"
    let after = NeuralEngineStatusJSON.json(restarted, readSecondsAgo: nil, locale: english)
    checkEqual(after["state"]?.stringValue, "normal", "after a restart in normal times the full object still says what happened")
    checkEqual(after["restart"]?["state"]?.stringValue, "stopped_checking", "stopped, checking SkyCut's next try")
    checkEqual(after["restart"]?["detail"]?.stringValue, "exit 0", "the detail only here (never shown to the person)")
    checkEqual(after["service"]?["running"], .null, "never read: running is unknown")
    var asked = NeuralEngineStatusReport()
    asked.requestedByAI = true
    checkEqual(NeuralEngineStatusJSON.json(asked, readSecondsAgo: nil, locale: english)["restart_requested"]?.boolValue, true,
               "the AI's pending request shows")
    var full4 = NeuralEngineStatusReport()
    full4.noSlotLeft = true
    let reopen = NeuralEngineStatusJSON.json(full4, readSecondsAgo: nil, locale: english)["hint"]?.stringValue ?? ""
    checkEqual(reopen, "Quit and reopen SkyCut to try again.", "no slot left, nothing waiting: the hint says what to do, once, never that it works")
    full4.state = .unknown
    full4.unavailable = [.soundLabels]
    full4.longestWait = 700
    let both = NeuralEngineStatusJSON.hint(full4, locale: english)
    check(both.hasPrefix("Unavailable: sound labels") && both.hasSuffix("Quit and reopen SkyCut to try again."), "beside a wait it says both (\(both))")
    var firstMinute = NeuralEngineStatusReport()
    firstMinute.service = .notRead
    firstMinute.serviceRunning = true
    check(firstMinute.canRestart, "the first reading found the service running: Restart… is offered before its busy verdict")
    firstMinute.serviceRunning = false
    check(!firstMinute.canRestart, "not running: no Restart…")
    let states: [NeuralEngineStatusReport.Restart] = [.none, .inProgress, .stopped(checking: false), .stopped(checking: true),
                                                      .stillEnding, .cancelled, .cannotTell, .targetGone, .notVerified, .failed]
    checkEqual(Set(states.map(NeuralEngineStatusJSON.restartState)).count, states.count, "every restart state has its own name")
    checkEqual(NeuralEngineStatusJSON.restartState(.inProgress), "in_progress", "from the click to the outcome: in progress, and no word of a password")

    var asking = stuck
    asking.state = .slow
    asking.requestedByAI = true
    asking.service = .notRunning
    asking.serviceRunning = false
    check(NeuralEngineWords.hint(asking)?.contains("nothing to stop now") == true,
          "asked by the AI with nothing running: the panel says there is nothing to stop now, beside no button")
    asking.serviceRunning = true
    asking.service = .busy(minutes: 3)
    check(NeuralEngineWords.hint(asking) == nil, "with the service running, Restart… is there and needs no such line")

    group("report: the same object for get_settings, in the App's language")
    let store = AppLanguageStore.shared
    let before = store.language
    store.language = .simplifiedChinese
    let chinese = NeuralEngineStatusJSON.hint(stuck, locale: Locale(identifier: "zh-Hans"))
    check(chinese.contains("图片识别") || chinese.contains("神经网络引擎"), "the hint follows the App's language (\(chinese))")
    store.language = before

    group("report: the two lines by their names, and the service's work nobody's in particular, in the three languages")
    for (language, skycut, service) in [(AppLanguage.english, "SkyCut’s recognition and voices", "macOS service shared by all apps"),
                                        (.simplifiedChinese, "SkyCut 的识别和配音", "所有 App 共用的系统服务"),
                                        (.spanish, "Reconocimiento y voces de SkyCut", "Servicio de macOS compartido por todas las apps")] {
        store.language = language
        let locale = Locale(identifier: language.rawValue)
        check(NeuralEngineWords.skyCutName == skycut && NeuralEngineWords.serviceName == service,
              "\(language.rawValue): \(NeuralEngineWords.skyCutName), \(NeuralEngineWords.serviceName)")
        for (state, line) in [(NeuralEngineStatusReport.State.unknown, NeuralEngineStatusReport.Service.idle), (.unknown, .notRunning), (.unknown, .busy(minutes: 3))] {
            var report = stuck
            (report.state, report.service) = (state, line)
            let hint = NeuralEngineStatusJSON.hint(report, locale: locale)
            check(hint.contains(NeuralEngineWords.namedService(line, locale: locale)) && hint.contains(service) && hint.hasSuffix(NeuralEngineWords.hint(report) ?? "-"),
                  "\(language.rawValue), \(line): what get_status passes on names it as the rows do, before it says anything of it (\(hint))")
        }
        // SkyCut can't see macOS's dialog: the line of a request under way is as true before it, or without one, as after it.
        let progress = NeuralEngineWords.restart(.inProgress) ?? ""
        check(!progress.isEmpty && !["password", "密码", "contraseña"].contains { progress.localizedCaseInsensitiveContains($0) },
              "\(language.rawValue): a request under way is said to be in progress, not to wait for a password (\(progress))")
        let now = NeuralEngineWords.service(.busy(minutes: 0), locale: locale), long = NeuralEngineWords.service(.busy(minutes: 3), locale: locale)
        check(!now.isEmpty && now.rangeOfCharacter(from: .decimalDigits) == nil && long.contains("3"),
              "\(language.rawValue): busy over a few seconds says no length (\(now)), over minutes it does (\(long))")
    }
    store.language = before
    checkEqual(NeuralEngineStatusJSON.json(seen(.busy(minutes: 0)), readSecondsAgo: 0, locale: english)["service"]?["busy_minutes"]?.doubleValue, 0,
               "get_status: busy, 0 minutes known")
}

private func seen(_ service: NeuralEngineStatusReport.Service) -> NeuralEngineStatusReport {
    var report = NeuralEngineStatusReport()
    report.requestedByAI = true
    report.service = service
    return report
}

/// The real tools: get_status and get_settings carry the monitor's one report, never a probe.
@MainActor func runReportToolChecks(_ folder: URL) async {
    group("report: get_status and get_settings through the real tools")
    do {
        guard let project = OpenProjects.shared.newProject(savingAs: folder.appendingPathComponent("status.skycut"), placement: .background) else {
            check(false, "could not make a background project: \(OpenProjects.shared.failure ?? "?")")
            return
        }
        defer { _ = OpenProjects.shared.close(project) }
        let status = try await AIProjectTools.status(AIToolArguments([:]), project).payload
        let settings = try await AISettingsTools.read(AIToolArguments(["section": "general"])).payload
        let fromStatus = status["neural_engine"]
        let fromSettings = settings["sections"]?["general"]?["neural_engine"]
        check(fromStatus != nil, "get_status has neural_engine")
        checkEqual(fromStatus, fromSettings, "get_settings' general section carries the same object")
        check(fromStatus?["state"]?.stringValue != nil, "with its state (\(String(describing: fromStatus)))")
        check(status["motion_rendering"] != nil, "beside motion_rendering")
    } catch {
        check(false, "get_status / get_settings failed: \(error)")
    }
}
