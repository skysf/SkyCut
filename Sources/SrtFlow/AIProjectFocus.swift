import AppKit
import Foundation
import SrtFlowMCPKit

// MARK: - set_view focus=true: one project's window to the front with the keyboard, then check that it really is
//
// What: the one deliberate exception to "the AI never takes the front" (user, 2026-12-11: only when the user asks to switch
// to or look at a project). Gives a background project a window (as set_view visible does), unhides SkyCut, brings back a
// minimized window, asks macOS for the front (NSApp.activate(): a request since macOS 14, which the system may decline),
// makes the window key, then checks within a bounded wait that never blocks the main thread (Task.sleep) that SkyCut is
// the active app and its key window is the project's. During a screen recording nothing moves (it would be recorded).
// Also get_status's editing_target and frontmost.
// Not: what is reported (AIProjectFocusReport, pure); reading AppKit (ProjectFront); the helper's Launch Services hand-off
// when macOS keeps the user's app in front (MCPFocusHandoff, skycut-mcp's ActivationHandoff); attaching windows
// (OpenProjects); the main window (AIEditorPresenter).
// Rules: docs/architecture/open-projects.md, "Focus"; docs/architecture/ai-control-mcp.md section 4 item 70.

@MainActor
enum AIProjectFocus {
    /// Whether to ask macOS for the front: always in production; `skip` is the GUI check's stand-in for macOS declining.
    enum Activation {
        case ask, skip
    }

    /// How long to wait for macOS to make SkyCut active: a granted request lands within tens of milliseconds, so past this
    /// it was declined (the helper then hands off and calls again).
    static let activationWait: Duration = .milliseconds(750)
    /// How long to wait, once SkyCut is active, for the window to settle: un-minimizing, a switch of Space.
    static let settleWait: Duration = .seconds(2)

    /// set_view mode=visible project=<id> focus=true. The router has checked that the project is this session's.
    static func setView(_ args: AIToolArguments, mode: AISession.ViewMode, project: VideoEditProject) async throws -> AIToolResult {
        if let problem = ProjectFocusRequest.problem(mode: mode.rawValue, project: try args.string("project")) {
            throw AIToolError(problem)
        }
        var payload = try await focus(project).json
        payload["view"] = .string(mode.rawValue)
        return .ok(.object(payload))
    }

    /// Brings the project's window to the front with the keyboard and reports what really is in front. `recording`: the
    /// GUI check's stand-in; otherwise the screen recording coordinator says.
    static func focus(
        _ project: VideoEditProject, recording: Bool? = nil, activation: Activation = .ask
    ) async throws -> ProjectFocusOutcome {
        AISession.shared.setViewMode(.visible, for: project)
        // A screen recording: nothing is brought forward or activated, not even behind (it would be recorded).
        guard !(recording ?? ScreenRecordingCoordinator.shared.isBusy) else {
            var facts = ProjectFront.facts(target: project)
            facts.recording = true
            return .decide(facts)
        }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        try await AIViewPlacement.place(project, .visible)
        if activation == .ask { NSApp.activate() }
        OpenProjects.shared.focus(project)
        return try await verify(project)
    }

    /// Reads what is in front every 50 ms until the project is focused, macOS evidently declined (still not active after
    /// `activationWait`) or `settleWait` is over.
    private static func verify(_ project: VideoEditProject) async throws -> ProjectFocusOutcome {
        let started = ContinuousClock.now
        while true {
            let facts = ProjectFront.facts(target: project)
            let outcome = ProjectFocusOutcome.decide(facts)
            let waited = ContinuousClock.now - started
            if outcome.focused || waited >= settleWait || (!facts.skycutActive && waited >= activationWait) { return outcome }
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
