import AppKit
import Foundation
import SrtFlowMCPKit

// MARK: - set_view focus=true: one project's window to the front with the keyboard, then check that it really is
//
// What: the one deliberate exception to "the AI never takes the front" (user, 2026-12-11: only when the user asks to switch
// to or look at a project). Gives a background project a window (as set_view visible does), unhides SkyCut, reopens a closed
// main window for its project, brings back a minimized window, asks macOS for the front (NSApp.activate(): a request since
// macOS 14, which the system may decline), makes the project's own window key, then checks within a bounded wait that
// never blocks the main thread (Task.sleep) that SkyCut is the active app and its key window is that window. A screen
// recording stops it before any move and during the wait (it would be recorded). Also get_status's editing_target and
// frontmost.
// Not: what is reported (AIProjectFocusReport, pure); reading AppKit (ProjectFront); validating the request before the
// router resolves the project, which it then resolves without claiming it (ProjectFocusRequest, AIToolRouter); the helper's
// Launch Services hand-off when macOS keeps the user's app in front (MCPFocusHandoff, skycut-mcp's ActivationHandoff);
// attaching windows (OpenProjects); the main window's editor (AIEditorPresenter).
// Rules: docs/architecture/open-projects.md, "Focus"; docs/architecture/ai-control-mcp.md section 4 item 70.

@MainActor
enum AIProjectFocus {
    /// Whether to ask macOS for the front: always in production; `skip` is the GUI check's stand-in for macOS declining.
    enum Activation {
        case ask, skip
    }

    /// What set_view focus=true runs: `focus` (the routing check puts a stand-in here, so routing is checked without moving
    /// a window on the Mac it runs on).
    static var perform: @MainActor (VideoEditProject) async throws -> ProjectFocusOutcome = { project in try await focus(project) }

    /// How long to wait for a closed main window to come back before answering no_window (the routing check shortens it).
    static var reopenWait: Duration = .seconds(3)
    /// Reopens the closed main window (the routing check puts a stand-in here that never opens one).
    static var reopenMainWindow: @MainActor () -> Void = { AIEditorPresenter.openMainWindow?(id: WindowID.main) }

    /// set_view mode=visible project=<id> focus=true. The router has checked the arguments (before resolving the project)
    /// and that the project is not another session's.
    static func setView(_ args: AIToolArguments, mode: AISession.ViewMode, project: VideoEditProject) async throws -> AIToolResult {
        if let problem = ProjectFocusRequest.problem(mode: mode.rawValue, project: try args.string("project")) {
            throw AIToolError(problem)
        }
        var payload = try await perform(project).json
        payload["view"] = .string(mode.rawValue)
        return .ok(.object(payload))
    }

    /// Brings the project's window to the front with the keyboard and reports what really is in front. `recording`: the
    /// checks' stand-in; otherwise the screen recording coordinator says, asked again before every move and in the wait.
    static func focus(
        _ project: VideoEditProject, recording: (@MainActor () -> Bool)? = nil, activation: Activation = .ask
    ) async throws -> ProjectFocusOutcome {
        let recordingNow = recording ?? { ScreenRecordingCoordinator.shared.isBusy }
        AISession.shared.setViewMode(.visible, for: project)
        // Before every move: a recording that has started (even since the last step) stops it, nothing more comes forward.
        func stopped() -> ProjectFocusOutcome? { recordingNow() ? answer(project, recording: true) : nil }
        if let stop = stopped() { return stop }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if let stop = stopped() { return stop }
        // The main window's project needs the main window itself, never another project's window: reopened only when it is
        // really gone (on the editor, as prepareEditor reopens it); a minimized one counts as there and is brought back below.
        // A recording seen while waiting for it stops focus, in the wait and at its end.
        if project === OpenProjects.shared.primary, ProjectFront.mainWindow() == nil {
            if MainWindowState.shared.section != .videoEdit { MainWindowState.shared.section = .videoEdit }
            reopenMainWindow()
            let deadline = ContinuousClock.now + reopenWait
            while ProjectFront.mainWindow() == nil, ContinuousClock.now < deadline {
                if let stop = stopped() { return stop }
                try await Task.sleep(for: .milliseconds(50))
            }
            if let stop = stopped() { return stop }
            guard ProjectFront.mainWindow() != nil else { return answer(project) }
        }
        if let stop = stopped() { return stop }
        try await AIViewPlacement.place(project, .visible)
        guard let window = ProjectFront.window(of: project) else { return answer(project) }
        if let stop = stopped() { return stop }
        if activation == .ask { NSApp.activate() }
        if let stop = stopped() { return stop }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return try await verify(project, recording: recordingNow)
    }

    /// What is in front now, judged for this project.
    private static func answer(_ project: VideoEditProject, recording: Bool = false) -> ProjectFocusOutcome {
        var facts = ProjectFront.facts(target: project)
        facts.recording = recording
        return .decide(facts)
    }

    /// Reads what is in front every 50 ms, a recording included, until ProjectFocusOutcome.stopsWaiting says.
    private static func verify(_ project: VideoEditProject, recording: @MainActor () -> Bool) async throws -> ProjectFocusOutcome {
        let started = ContinuousClock.now
        while true {
            var facts = ProjectFront.facts(target: project)
            facts.recording = recording()
            let outcome = ProjectFocusOutcome.decide(facts)
            if ProjectFocusOutcome.stopsWaiting(outcome, active: facts.skycutActive, waited: ContinuousClock.now - started) {
                return outcome
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// get_status: editing_target (decided the way the router decides a call without `project`, including a helper that
    /// still remembers a project from before SkyCut restarted) and frontmost.
    static func statusJSON(context: AICallContext?) -> [String: JSONValue] {
        let sessions = AIProjectSessions.shared
        let decision = AIProjectTargeting.decide(
            explicitID: nil, remembered: context?.remembered, session: context?.session ?? AIProjectSessions.anonymous,
            open: sessions.openProjects, ownership: sessions.ownership, now: Date(), run: AIProjectBinding.runID
        )
        let target = ProjectFrontReport.editingTarget(decision) { id in
            OpenProjects.shared.project(shortID: id).map { (name: $0.projectName, shownIn: AIProjectStatus.shownIn($0)) }
        }
        return ["editing_target": target, "frontmost": ProjectFrontReport.frontmost(ProjectFront.facts(target: nil))]
    }
}
