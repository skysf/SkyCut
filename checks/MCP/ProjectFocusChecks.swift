import Foundation
import SrtFlowMCPKit

// set_view focus=true and get_status's front (2026-12-11, docs/architecture/open-projects.md "Focus"):
// - what is reported for each thing SkyCut can see after asking for the front (ProjectFocusOutcome.decide): focused, and
//   every reason with its plain sentence;
// - when focus may be asked at all, judged before the router resolves the project (ProjectFocusRequest), when the wait
//   stops (stopsWaiting), get_status's frontmost and editing_target (ProjectFrontReport);
// - Codex CXFOCUS1 (fix round 1): another project's window in the target's place is never focus (3); a sheet or panel holding
//   the keyboard is not focus and is named (5); another Space wins over the keyboard (7); a recording stops the wait (2);
// - the helper's half: which answers ask for the hand-off (MCPFocusHandoff.wants), which `open` runs it (openTool), and the
//   real helper against a fake App and a fake `open`: one hand-off and one more call, never a loop, nothing for anything else;
// - the card, the parameter and the guide's focus section.
// The real App, windows and activation: scripts/gui-smoke/e2e/project_focus.py in scripts/check-e2e.sh (CI's graphical shard).

func runProjectFocusChecks() {
    runFocusOutcomeChecks()
    runFocusRequestChecks()
    runFrontReportChecks()
    runHandoffDecisionChecks()
    runHelperHandoffChecks()
    runFocusWordingChecks()
}

private func window(_ project: String?, _ title: String = "Trip") -> ProjectFocusFacts.Window {
    ProjectFocusFacts.Window(project: project, title: title)
}

/// SkyCut active with p2's window key: the focused case every other case changes one thing of.
private func focusedFacts() -> ProjectFocusFacts {
    ProjectFocusFacts(skycutActive: true, frontmostApp: "SkyCut", key: window("p2"), keyIsTarget: true, targetProject: "p2",
                      target: window("p2"))
}

private func runFocusOutcomeChecks() {
    let focused = ProjectFocusOutcome.decide(focusedFacts())
    check(focused.focused && focused.reason == nil && focused.message == nil, "SkyCut active, the project's window key: focused")
    checkEqual(focused.frontmostProjectID, "p2", "focused reports the key window's project")
    checkEqual(focused.windowTitle, "Trip", "focused reports the key window's title")
    checkEqual(focused.frontmostApp, nil, "SkyCut itself is not named as the app in front")
    checkEqual(focused.json["focused"], .bool(true), "the answer says focused true")
    check(focused.json["reason"] == nil && focused.json["message"] == nil, "a focused answer has no reason or message")

    func reason(_ change: (inout ProjectFocusFacts) -> Void) -> ProjectFocusOutcome {
        var facts = focusedFacts()
        change(&facts)
        return ProjectFocusOutcome.decide(facts)
    }
    let recording = reason { $0.recording = true }
    checkEqual(recording.reason, .screenRecording, "a screen recording wins over everything")
    check(recording.message?.contains("recording") == true
            && recording.message?.contains("stopped bringing the project forward when it saw it") == true,
          "the recording sentence says SkyCut stopped when it saw it, not that nothing moved: \(recording.message ?? "")")
    checkEqual(reason { $0.target = nil; $0.keyIsTarget = false }.reason, .noWindow, "no window for the project: no_window")
    checkEqual(reason { $0.skycutHidden = true; $0.skycutActive = false }.reason, .stillHidden, "SkyCut still hidden: still_hidden")

    let declined = reason { $0.skycutActive = false; $0.frontmostApp = "Terminal" }
    checkEqual(declined.reason, .anotherAppInFront, "macOS kept another app in front: another_app_in_front")
    checkEqual(declined.frontmostApp, "Terminal", "the app macOS kept in front is named")
    check(declined.frontmostProjectID == nil && declined.windowTitle == nil,
          "while another app is in front no SkyCut window counts as the front one")
    check(declined.message?.contains("Terminal") == true && declined.message?.contains("Dock icon") == true,
          "the sentence names the app and what the user can click: \(declined.message ?? "")")
    checkEqual(declined.json["frontmost_project_id"], .null, "frontmost_project_id is null, not missing, while another app is in front")
    checkEqual(declined.json["frontmost_app"], .string("Terminal"), "the answer carries frontmost_app")
    let unnamed = reason { $0.skycutActive = false; $0.frontmostApp = nil }
    check(unnamed.message?.contains("another app") == true, "no app name: the sentence says another app")

    checkEqual(reason { $0.target?.miniaturized = true; $0.target?.visible = false }.reason, .stillMinimized,
               "the window still in the Dock: still_minimized")
    checkEqual(reason { $0.target?.visible = false }.reason, .noWindow, "a window that is not on screen any more: no_window")
    let other = reason { $0.key = window("p1", "Export"); $0.keyIsTarget = false }
    checkEqual(other.reason, .otherWindowHasKeyboard, "another SkyCut window kept the keyboard")
    checkEqual(other.frontmostProjectID, "p1", "the front project is the one whose window has the keyboard")
    check(other.message?.contains("\"Export\"") == true, "the sentence names that window: \(other.message ?? "")")
    let settings = reason { $0.key = window(nil, "Settings"); $0.keyIsTarget = false }
    checkEqual(settings.frontmostProjectID, nil, "a window that shows no project reports no project")
    let space = reason { $0.target?.onActiveSpace = false }
    checkEqual(space.reason, .otherSpace, "the key window is on another Space: other_space")
    // Finding 7: another Space explains it even while another window of SkyCut holds the keyboard, or the window reads hidden.
    checkEqual(reason { $0.target?.onActiveSpace = false; $0.keyIsTarget = false; $0.key = window("p1", "Main") }.reason, .otherSpace,
               "the window on another Space, another window key: other_space, not other_window_has_keyboard")
    checkEqual(reason { $0.target?.onActiveSpace = false; $0.target?.visible = false }.reason, .otherSpace,
               "the window on another Space and not visible here: other_space, not no_window")
    // Finding 3: with the main window closed, another project's window found in the target's place is never focus.
    let borrowed = reason { $0.targetProject = "p1"; $0.key = window("p2", "Other") }
    checkEqual(borrowed.reason, .otherWindowHasKeyboard, "p2's window key while p1 was asked: not focused (other_window_has_keyboard)")
    checkEqual(borrowed.frontmostProjectID, "p2", "the answer names the project really in front")
    checkEqual(reason { $0.targetProject = nil }.reason, .otherWindowHasKeyboard, "no requested project: never focused")
    // Finding 5: a sheet or panel of the project holding the keyboard is not focus, and is named.
    let sheet = reason { $0.keyIsTarget = false; $0.keyPanel = "Export" }
    checkEqual(sheet.reason, .otherWindowHasKeyboard, "an Export sheet of the project holds the keyboard: other_window_has_keyboard")
    checkEqual(sheet.frontmostProjectID, "p2", "the project in front is still the one asked for")
    check(sheet.message?.contains("\"Export\" panel") == true, "the sentence names the panel: \(sheet.message ?? "")")
    let untitled = reason { $0.keyIsTarget = false; $0.keyPanel = "" }
    check(untitled.message?.contains("an open panel") == true, "an untitled panel is still called a panel: \(untitled.message ?? "")")
    check(space.message?.contains("full screen") == false, "a window on another desktop is not called full screen")
    let fullScreen = reason { $0.target?.onActiveSpace = false; $0.target?.fullScreen = true }
    check(fullScreen.message?.contains("full screen") == true, "a window in its own full-screen Space says so")

    checkEqual(ProjectFocusReason.anotherAppInFront.rawValue, MCPFocusHandoff.anotherAppInFront,
               "the reason the helper hands off on is the one SkyCut answers")
    let codes = ProjectFocusReason.allCases.map(\.rawValue)
    checkEqual(Set(codes).count, codes.count, "every reason code is its own")
    check(Set(codes).isSubset(of: catalogKnownNames()), "every reason code is a known name for the guide's wording checks")
    check(codes.allSatisfy { $0.range(of: #"^[a-z]+(_[a-z]+)+$"#, options: .regularExpression) != nil }, "reason codes are snake_case")
    for code in ProjectFocusReason.allCases {
        let outcome = ProjectFocusOutcome(reason: code, frontmostApp: "Terminal")
        let sentence = outcome.message ?? ""
        check(!sentence.isEmpty && sentence.hasSuffix(".") && sentence.range(of: #"\p{Han}"#, options: .regularExpression) == nil,
              "\(code.rawValue) has one plain English sentence: \(sentence)")
        checkEqual(outcome.json["reason"], .string(code.rawValue), "\(code.rawValue) is the answer's reason")
        checkEqual(outcome.json["focused"], .bool(false), "\(code.rawValue) answers focused false")
    }
}

private func runFocusRequestChecks() {
    // The router judges these before it resolves the project, so a refused call claims nothing (finding 1).
    let valid: [JSONValue] = [["mode": "visible", "project": "p2", "focus": true], ["mode": "visible", "project": "p2", "focus": "true"],
                              ["mode": "background"], ["mode": "visible", "focus": false], ["mode": "Visible", "project": "p2"]]
    for arguments in valid {
        checkEqual(ProjectFocusRequest.problem(args(arguments.objectValue ?? [:])), nil, "set_view may go ahead: \(arguments.encodedString())")
    }
    let refused: [(JSONValue, String)] = [
        (["mode": "background", "project": "p1", "focus": true], "mode=visible"), (["mode": "visible", "focus": true], "needs project"),
        (["mode": "visible", "project": "p1", "focus": "maybe"], "focus must be true or false"),
        (["mode": "sideways", "project": "p1", "focus": true], "mode must be one of"), (["project": "p1", "focus": true], "mode is required"),
        (["mode": "visible", "project": ["p1"], "focus": true], "project must be a string")
    ]
    for (arguments, words) in refused {
        let problem = ProjectFocusRequest.problem(args(arguments.objectValue ?? [:])) ?? ""
        check(problem.contains(words), "set_view \(arguments.encodedString()) is refused before the project is resolved: \(problem)")
    }
    check(ProjectFocusRequest.isFocus(.setView, args(["mode": "visible", "project": "p2", "focus": true])), "a focus request shows only")
    check(!ProjectFocusRequest.isFocus(.setView, args(["mode": "visible", "project": "p2"])), "set_view without focus claims as before")
    check(!ProjectFocusRequest.isFocus(.getTimeline, args(["focus": true])), "only set_view can be a focus request")
    // Whole numbers beyond Int (Codex CXFOCUS1R2 other finding 1): the string reader every tool uses traps no more, and every
    // value that read before reads the same; set_view's pre-check reaches it before the ownership refusal.
    let readings: [(Double, String)] = [(1e20, "1e+20"), (-1e20, "-1e+20"), (9_223_372_036_854_775_808, "9.223372036854776e+18"),
                                        (42, "42"), (-7, "-7"), (1.5, "1.5"), (-0.0, "0"), (9_007_199_254_740_992, "9007199254740992")]
    for (number, text) in readings {
        checkEqual(try? args(["mode": .number(number)]).string("mode"), text, "the string reader on \(number)")
    }
    let huge = ProjectFocusRequest.problem(args(["mode": .number(1e20), "project": "p2", "focus": true])) ?? ""
    check(huge.contains("mode must be one of"), "set_view mode: 1e20 is refused cleanly, not read as a whole number: \(huge)")
    // The main window's presence (Codex CXFOCUS1R2 finding 4): a minimized one is there; only a really gone one is reopened.
    checkEqual(MainWindowPresence.of(listed: false, visible: false, miniaturized: false), .gone, "no main window listed: gone")
    checkEqual(MainWindowPresence.of(listed: true, visible: true, miniaturized: false), .open, "listed and visible: open")
    checkEqual(MainWindowPresence.of(listed: true, visible: false, miniaturized: true), .minimized,
               "minimized (not visible, so it cannot become main): there, brought back from the Dock, never reopened")
    checkEqual(MainWindowPresence.of(listed: true, visible: false, miniaturized: false), .gone,
               "listed but neither visible nor minimized: closed (AppKit keeps a closed window's object listed)")
    // The wait stops at focus, at a recording, when macOS evidently declined, or when the settle time is over.
    let declinedNow = ProjectFocusOutcome(reason: .anotherAppInFront)
    check(ProjectFocusOutcome.stopsWaiting(ProjectFocusOutcome(reason: nil), active: true, waited: .zero), "focused stops the wait")
    check(ProjectFocusOutcome.stopsWaiting(ProjectFocusOutcome(reason: .screenRecording), active: true, waited: .zero),
          "a recording that started meanwhile stops the wait at once (finding 2)")
    check(!ProjectFocusOutcome.stopsWaiting(declinedNow, active: false, waited: .milliseconds(300)), "not active yet: still waiting")
    check(ProjectFocusOutcome.stopsWaiting(declinedNow, active: false, waited: ProjectFocusOutcome.activationWait),
          "still not active after the activation wait: macOS declined")
    check(!ProjectFocusOutcome.stopsWaiting(ProjectFocusOutcome(reason: .stillMinimized), active: true, waited: .seconds(1)),
          "active but still coming back from the Dock: still waiting")
    check(ProjectFocusOutcome.stopsWaiting(ProjectFocusOutcome(reason: .stillMinimized), active: true, waited: ProjectFocusOutcome.settleWait),
          "the settle time is over")
    checkEqual(ProjectFocusRequest.problem(mode: "visible", project: "p2"), nil, "mode=visible with a project may focus")
    check(ProjectFocusRequest.problem(mode: "background", project: "p2")?.contains("mode=visible") == true,
          "focus with mode=background is refused before anything moves")
    check(ProjectFocusRequest.problem(mode: "visible", project: nil)?.contains("needs project") == true,
          "focus without project is refused: the router checks only a named project is this session's")
    check(ProjectFocusRequest.problem(mode: "visible", project: "")?.contains("needs project") == true, "an empty project is no project")
}

private func runFrontReportChecks() {
    var facts = focusedFacts()
    facts.front = window("p3", "Behind")
    checkEqual(ProjectFrontReport.frontmost(facts),
               .object(["skycut_active": true, "project": "p2", "window_title": "Trip", "app": "SkyCut"]),
               "SkyCut active: frontmost is its key window's project")
    facts.skycutActive = false
    facts.frontmostApp = "Codex"
    checkEqual(ProjectFrontReport.frontmost(facts),
               .object(["skycut_active": false, "project": "p3", "window_title": "Behind", "app": "Codex"]),
               "SkyCut behind another app: frontmost names that app and SkyCut's front project window behind it")
    facts.skycutHidden = true
    checkEqual(ProjectFrontReport.frontmost(facts),
               .object(["skycut_active": false, "project": .null, "window_title": .null, "app": "Codex", "skycut_hidden": true]),
               "SkyCut hidden: no SkyCut window is in view")
    let none = ProjectFocusFacts(skycutActive: true, frontmostApp: "SkyCut")
    checkEqual(ProjectFrontReport.frontmost(none),
               .object(["skycut_active": true, "project": .null, "window_title": .null, "app": "SkyCut"]),
               "SkyCut active with no key window: project and window_title are null, not missing")

    let describe: (String) -> (name: String, shownIn: String)? = { id in
        switch id {
        case "p2": return (name: "Trip", shownIn: "own window")
        case "p1": return (name: "Untitled", shownIn: "main window")
        default: return nil
        }
    }
    checkEqual(ProjectFrontReport.editingTarget(.use("p2"), describe: describe),
               .object(["project": "p2", "name": "Trip", "shown_in": "own window"]), "a call without project goes to p2")
    checkEqual(ProjectFrontReport.editingTarget(.adopt("p1"), describe: describe),
               .object(["project": "p1", "name": "Untitled", "shown_in": "main window"]),
               "the free main-window project a call would take over is the editing target")
    checkEqual(ProjectFrontReport.editingTarget(.refuse("Not done: SkyCut was restarted."), describe: describe),
               .object(["project": .null, "refusal": "Not done: SkyCut was restarted."]),
               "a call without project would be refused: project null with that refusal")
    checkEqual(ProjectFrontReport.editingTarget(.use("p9"), describe: describe), .object(["project": .null]),
               "a project that closed meanwhile is not reported")
}

/// A set_view answer as the App writes it (AIToolResult.json): the payload as one text item.
private func setViewAnswer(_ payload: JSONValue, isError: Bool = false) -> JSONValue {
    MCPBridge.textResult(payload.encodedString(), isError: isError)
}

private let declinedPayload: JSONValue = ["focused": false, "reason": "another_app_in_front", "frontmost_app": "Terminal"]
private let focusArguments: JSONValue = ["mode": "visible", "project": "p2", "focus": true]

private func runHandoffDecisionChecks() {
    let tool = MCPToolName.setView.rawValue
    check(MCPFocusHandoff.wants(tool: tool, arguments: focusArguments, result: setViewAnswer(declinedPayload)),
          "set_view focus=true answered another_app_in_front asks for the hand-off")
    check(MCPFocusHandoff.wants(tool: tool, arguments: ["mode": "visible", "project": "p2", "focus": "true"],
                                result: setViewAnswer(declinedPayload)), "focus given as \"true\" counts like the tools read it")
    let noted = MCPBridge.addingNote("Note: SkyCut was not running, so it was just started.", to: setViewAnswer(declinedPayload))
    check(MCPFocusHandoff.wants(tool: tool, arguments: focusArguments, result: noted), "a note before the answer does not hide it")
    check(!MCPFocusHandoff.wants(tool: tool, arguments: ["mode": "visible", "project": "p2"], result: setViewAnswer(declinedPayload)),
          "no hand-off without focus=true")
    check(!MCPFocusHandoff.wants(tool: tool, arguments: ["mode": "visible", "focus": false], result: setViewAnswer(declinedPayload)),
          "no hand-off with focus=false")
    check(!MCPFocusHandoff.wants(tool: "get_status", arguments: focusArguments, result: setViewAnswer(declinedPayload)),
          "no hand-off for another tool")
    check(!MCPFocusHandoff.wants(tool: tool, arguments: focusArguments, result: setViewAnswer(declinedPayload, isError: true)),
          "no hand-off after an error")
    for payload: JSONValue in [["focused": true, "frontmost_project_id": "p2"], ["focused": false, "reason": "screen_recording"],
                               ["focused": false, "reason": "other_space"], ["focused": false, "reason": "still_hidden"]] {
        check(!MCPFocusHandoff.wants(tool: tool, arguments: focusArguments, result: setViewAnswer(payload)),
              "no hand-off for \(payload.encodedString())")
    }
    check(!MCPFocusHandoff.wants(tool: tool, arguments: focusArguments, result: MCPBridge.textResult("not json")),
          "no hand-off for an answer that is not JSON")

    checkEqual(MCPFocusHandoff.openTool(insideApp: true, environment: [:]), "/usr/bin/open",
               "the helper inside SkyCut's bundle hands off with /usr/bin/open")
    checkEqual(MCPFocusHandoff.openTool(insideApp: false, environment: [:]), nil,
               "a helper outside an app bundle never hands off (Launch Services would start the installed SkyCut)")
    checkEqual(MCPFocusHandoff.openTool(insideApp: true, environment: ["SRTFLOW_MCP_SOCKET": "/tmp/x.sock"]), nil,
               "a helper talking to a test App never runs the real open")
    checkEqual(MCPFocusHandoff.openTool(insideApp: false, environment: ["SRTFLOW_MCP_SOCKET": "/tmp/x.sock", "SRTFLOW_MCP_OPEN": "/tmp/open"]),
               "/tmp/open", "a check's fake open is used")
}

/// A fake App that answers set_view from a script of payloads (anything else: ok), and records every request.
private final class FocusFakeApp: @unchecked Sendable {
    let path: String
    private let lock = NSLock()
    private var answers: [JSONValue]
    private var seen: [String] = []

    init(answers: [JSONValue]) throws {
        self.answers = answers
        path = NSTemporaryDirectory() + "srtflow-mcp-focus-\(getpid())-\(UUID().uuidString.prefix(6)).sock"
        let fd = try MCPUnixSocket.listen(path: path)
        Thread { [weak self] in
            while let client = MCPUnixSocket.accept(fd) {
                guard let self, let line = try? MCPUnixSocket.readLine(client),
                      let request = try? JSONDecoder().decode(MCPBridge.Request.self, from: line) else {
                    close(client)
                    continue
                }
                let response = MCPBridge.Response(id: request.id, result: self.answer(request))
                if let data = try? JSONEncoder().encode(response) { try? MCPUnixSocket.writeLine(client, data) }
                close(client)
            }
        }.start()
    }

    private func answer(_ request: MCPBridge.Request) -> JSONValue {
        lock.lock()
        defer { lock.unlock() }
        seen.append(request.tool)
        guard request.tool == MCPToolName.setView.rawValue, !answers.isEmpty else { return MCPBridge.textResult("ok") }
        return setViewAnswer(answers.removeFirst())
    }

    var tools: [String] {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }
}

/// Runs the real helper on one tool call against a fake App and a fake `open` that writes its arguments to a file.
private func helperRun(_ answers: [JSONValue], tool: String = "set_view", arguments: JSONValue = focusArguments)
    -> (result: JSONValue?, forwarded: [String], opened: [String]) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("srtflow-mcp-focus-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let open = folder.appendingPathComponent("open")
    let log = folder.appendingPathComponent("open.log")
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" >> \"\(log.path)\"\n".write(to: open, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path)
    } catch {
        check(false, "could not write the fake open: \(error)")
        return (nil, [], [])
    }
    let app: FocusFakeApp
    do { app = try FocusFakeApp(answers: answers) } catch {
        check(false, "focus fake app could not listen: \(error)")
        return (nil, [], [])
    }
    let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments.encodedString())}}"#
    let messages = talkToHelper([call], socket: app.path, environment: ["SRTFLOW_MCP_OPEN": open.path]).messages
    let opened = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    return (messages.first?["result"], app.tools, opened)
}

private func payload(of result: JSONValue?) -> JSONValue? {
    result?["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.compactMap { try? JSONValue.decode(Data($0.utf8)) }.last
}

private func runHelperHandoffChecks() {
    let focusedPayload: JSONValue = ["focused": true, "frontmost_project_id": "p2", "window_title": "Trip"]
    let handedOff = helperRun([declinedPayload, focusedPayload])
    checkEqual(handedOff.forwarded, ["set_view", "set_view"], "declined: the helper hands off and sends the same call once more")
    checkEqual(handedOff.opened, ["-b", "com.srtflow.SrtFlow"], "the hand-off opens SkyCut by its bundle id, without -g")
    checkEqual(payload(of: handedOff.result)?["focused"], .bool(true), "the AI gets the second answer, SkyCut's own check")

    let twice = helperRun([declinedPayload, declinedPayload, focusedPayload])
    checkEqual(twice.forwarded, ["set_view", "set_view"], "declined again after the hand-off: no third call (never a loop)")
    checkEqual(twice.opened, ["-b", "com.srtflow.SrtFlow"], "only one hand-off per call")
    checkEqual(payload(of: twice.result)?["reason"], .string("another_app_in_front"), "the AI is told macOS kept the other app")

    let recording = helperRun([["focused": false, "reason": "screen_recording"]])
    check(recording.forwarded == ["set_view"] && recording.opened.isEmpty, "during a screen recording nothing is handed off")
    let focused = helperRun([focusedPayload])
    check(focused.forwarded == ["set_view"] && focused.opened.isEmpty, "focused at once: no hand-off")
    let plain = helperRun([declinedPayload], arguments: ["mode": "visible", "project": "p2"])
    check(plain.forwarded == ["set_view"] && plain.opened.isEmpty, "set_view without focus never hands off")
    let other = helperRun([], tool: "get_status", arguments: [:])
    check(other.forwarded == ["get_status"] && other.opened.isEmpty, "another tool never hands off")
}

private func runFocusWordingChecks() {
    let definition = MCPToolName.setView.definition
    let focus = definition.inputSchema["properties"]?["focus"]
    checkEqual(focus?["type"], .string("boolean"), "set_view takes focus, a boolean")
    check(definition.inputSchema["required"] == ["mode"], "focus stays optional: set_view still needs only mode")
    check(definition.description.contains("only when the user asks") && definition.description.contains("never to check your work"),
          "the card says when to focus and when not: \(definition.description)")
    let guide = MCPGuide.answer(topic: "set_view", section: "focus")["text"]?.stringValue ?? ""
    for word in ["focus=true", "frontmost_project_id", "window_title", "another_app_in_front", "screen_recording", "get_status"] {
        check(guide.contains(word), "the set_view guide's focus section names \(word)")
    }
    for reason in ProjectFocusReason.allCases {
        check(guide.contains(reason.rawValue), "the set_view guide's focus section explains \(reason.rawValue)")
    }
    let front = MCPGuide.answer(topic: "get_status", section: "front")["text"]?.stringValue ?? ""
    for word in ["editing_target", "frontmost", "skycut_active", "window_title", "set_view focus=true"] {
        check(front.contains(word), "the get_status guide's front section names \(word)")
    }
}
