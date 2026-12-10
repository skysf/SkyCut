import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// set_view focus=true through the real router (Codex CXFOCUS1 finding 1, FOCUS1 fix round 1; docs/architecture/open-projects.md
// "Focus"). A session edits its own project; the user's project is open and nobody's. Focus requests that must be refused
// (mode=background, a focus that is not a boolean, an unknown mode) and a focus request that goes ahead (its window part a
// stand-in: nothing moves on the Mac this runs on) must leave ownership and the session's default where they were: nobody
// owns the user's project, the next get_timeline {} still reads the session's own project, and no answer stamps the shown
// project for the helper. Another session's project is refused. A screen recording that starts after the first check stops
// focus before anything moves (finding 2, the `recording` seam). Codex CXFOCUS1R2: a whole number beyond Int as `mode` is
// refused cleanly, never a trap (other finding 1); a recording seen while waiting for a closed main window, or when that
// wait ends, stops focus (finding 3; the open action a stand-in that never opens one). Real router, projects, sessions;
// background projects only, and this process has no windows.
@MainActor func runFocusRoutingChecks(_ root: URL) async throws {
    let session = "focus-routing-\(UUID())"
    let mine = try LookProject(folder: root.appendingPathComponent("focus-mine"), name: "Mine", session: session, sources: [], count: 0)
    let users = try LookProject(folder: root.appendingPathComponent("focus-users"), name: "Users", session: session, sources: [], count: 0)
    let theirs = try LookProject(folder: root.appendingPathComponent("focus-theirs"), name: "Theirs", session: "other-\(UUID())",
                                 sources: [], count: 0)
    let sessions = AIProjectSessions.shared
    sessions.own(mine.project, session: session, client: "FocusRoutingCheck")
    sessions.noteCall(session: theirs.session)
    sessions.own(theirs.project, session: theirs.session, client: "OtherSession")
    let standIn = AIProjectFocus.perform
    var shown: [String] = []
    AIProjectFocus.perform = { project in
        shown.append(project.shortID)
        return ProjectFocusOutcome(reason: nil, frontmostProjectID: project.shortID, windowTitle: "stand-in")
    }
    defer {
        AIProjectFocus.perform = standIn
        for project in [mine, users, theirs] {
            sessions.release(project.project)
            _ = OpenProjects.shared.close(project.project)
        }
    }
    let router = AIToolRouter(lines: AICallLines())
    // As the helper sends it: an explicit project it has not recorded carries no stamp; a call without one carries its last.
    func call(_ tool: MCPToolName, _ arguments: JSONValue) async -> AIToolRouter.Answer {
        let explicit = arguments["project"] != nil
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: arguments, client: "FocusRoutingCheck",
                                        project: explicit ? nil : sessions.stamp(mine.project), session: session)
        return await router.routeValidated(request, tool: tool, begin: { true })
    }
    func unchanged(_ step: String) async {
        require(sessions.owner(of: users.project) == nil, "\(step): the user's project is still nobody's")
        require(sessions.ownership.current(of: session) == mine.project.shortID, "\(step): the session's default is still its own project")
        let next = await call(.getTimeline, [:])
        require(next.project?.id == mine.project.shortID && !failed(next),
                "\(step): the next get_timeline {} reads the session's own project, not \(next.project?.id ?? "none")")
    }
    for refused: JSONValue in [["mode": "background", "project": .string(users.project.shortID), "focus": true],
                               ["mode": "visible", "project": .string(users.project.shortID), "focus": "maybe"],
                               ["mode": "sideways", "project": .string(users.project.shortID), "focus": true]] {
        let answer = await call(.setView, refused)
        require(failed(answer) && answer.project == nil, "set_view \(refused.encodedString()) is refused with no stamp")
        await unchanged("after the refused \(refused.encodedString())")
    }
    let focused = await call(.setView, ["mode": "visible", "project": .string(users.project.shortID), "focus": true])
    require(!failed(focused) && payload(focused)["focused"] == true, "a valid focus request goes ahead: \(focused.result.encodedString())")
    require(focused.project == nil, "a focus answer stamps no project for the helper")
    require(shown == [users.project.shortID], "the focus ran once, for the user's project (\(shown))")
    await unchanged("after a focus that went ahead")
    let held = await call(.setView, ["mode": "visible", "project": .string(theirs.project.shortID), "focus": true])
    require(failed(held) && shown == [users.project.shortID], "another session's project is refused before anything moves")
    require(sessions.owner(of: theirs.project)?.session == theirs.session, "and stays that session's")
    for huge: JSONValue in [["mode": .number(1e20), "project": .string(theirs.project.shortID)], ["mode": .number(-1e20)],
                            ["mode": .number(1e20), "project": .string(users.project.shortID), "focus": true]] {
        let answer = await call(.setView, huge)
        require(failed(answer) && answer.project == nil, "set_view \(huge.encodedString()) is refused cleanly, never a trap")
    }
    require(sessions.owner(of: theirs.project)?.session == theirs.session && shown == [users.project.shortID],
            "a whole number beyond Int as mode moved and claimed nothing")
    await unchanged("after mode: 1e20")

    // A recording that starts after the first check: stopped before anything moves (no window attached, nothing activated).
    var asked = 0
    let late = try await AIProjectFocus.focus(users.project, recording: { asked += 1; return asked > 1 })
    require(late.reason == .screenRecording, "a recording that started after the first check answers screen_recording")
    require(OpenProjects.shared.isHeadless(users.project), "and no window was attached for the project")
    let early = try await AIProjectFocus.focus(users.project, recording: { true })
    require(early.reason == .screenRecording && OpenProjects.shared.isHeadless(users.project), "a recording from the start: nothing moves")

    // The main window's project with its main window gone: reopened through a stand-in that never opens one.
    let primary = OpenProjects.shared.primary
    let section = MainWindowState.shared.section, view = AISession.shared.viewMode(for: primary)
    let reopen = AIProjectFocus.reopenMainWindow, wait = AIProjectFocus.reopenWait
    var reopened = 0
    AIProjectFocus.reopenMainWindow = { reopened += 1 }
    defer {
        AIProjectFocus.reopenMainWindow = reopen
        AIProjectFocus.reopenWait = wait
        MainWindowState.shared.section = section
        AISession.shared.setViewMode(view, for: primary)
    }
    var calls = 0
    let started = ContinuousClock.now
    let midWait = try await AIProjectFocus.focus(primary, recording: { calls += 1; return calls > 2 })
    let took = ContinuousClock.now - started
    require(reopened == 1, "the gone main window was asked to reopen once (\(reopened))")
    require(midWait.reason == .screenRecording && took < .seconds(1),
            "a recording seen while waiting for the main window stops focus at once: \(midWait.reason?.rawValue ?? "focused") after \(took)")
    AIProjectFocus.reopenWait = .zero
    calls = 0
    let atEnd = try await AIProjectFocus.focus(primary, recording: { calls += 1; return calls > 2 })
    require(atEnd.reason == .screenRecording, "a recording seen when the wait ends: screen_recording, not \(atEnd.reason?.rawValue ?? "focused")")
    let never = try await AIProjectFocus.focus(primary, recording: { false })
    require(never.reason == .noWindow, "the main window never came back: no_window (\(never.reason?.rawValue ?? "focused"))")
    print("focus routing: refused focus requests claim nothing; a focus that went ahead claimed nothing and stamped nothing; "
          + "the next get_timeline {} kept the session's project; another session's project refused; mode 1e20 refused without "
          + "a trap; a late recording stopped focus, also while and when the main window's reopen wait ended")
}

private func failed(_ answer: AIToolRouter.Answer) -> Bool { answer.result["isError"]?.boolValue == true }

private func payload(_ answer: AIToolRouter.Answer) -> JSONValue {
    let texts = answer.result["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue } ?? []
    return texts.compactMap { try? JSONValue.decode(Data($0.utf8)) }.last ?? .null
}
