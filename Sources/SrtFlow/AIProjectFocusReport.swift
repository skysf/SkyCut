import Foundation
import SrtFlowMCPKit

// MARK: - set_view focus=true and get_status's front: what is reported (pure values)
//
// What: from what SkyCut sees after asking for the front (ProjectFocusFacts), whether the project is focused and, if not,
// the stable reason and one plain sentence; when focus=true may be asked at all; get_status's editing_target (the project
// a call without `project` goes to) and frontmost (the app in front and SkyCut's front project window).
// Not: reading AppKit or moving windows (ProjectFront, AIProjectFocus); which project a call goes to (AIProjectTargeting).
// Pure, so scripts/check-mcp.sh tests every reason (checks/MCP/ProjectFocusChecks.swift). Rules: docs/architecture/
// open-projects.md, "Focus"; docs/architecture/ai-control-mcp.md section 4 item 70.

/// What SkyCut sees after asking macOS for the front.
struct ProjectFocusFacts: Equatable {
    struct Window: Equatable {
        /// The project this window shows (its own window, or the main window on the editor); nil for any other window.
        var project: String?
        var title: String
        var visible = true
        var miniaturized = false
        var onActiveSpace = true
        var fullScreen = false
    }

    /// A screen recording is running (checked again before every move and in the wait): nothing more is brought forward.
    var recording = false
    var skycutActive: Bool
    var skycutHidden = false
    /// The app macOS has in front (it owns the menu bar), by name.
    var frontmostApp: String?
    /// The window the keyboard belongs to: SkyCut's key window, a sheet or child window counted as the window it belongs to.
    var key: Window?
    /// The sheet or panel that really holds the keyboard when it is not `key` itself (its title; "" when it has none).
    var keyPanel: String?
    /// The project's own window itself is the key window (not a sheet or panel of it).
    var keyIsTarget = false
    /// The project the request named.
    var targetProject: String?
    /// The project's window after SkyCut placed it, found by its own identity (nil: it has none).
    var target: Window?
    /// SkyCut's front-most visible project window on this Space (get_status, while SkyCut is not active).
    var front: Window?
}

/// Why the project is not in front with the keyboard. The raw values are the contract (`reason` in set_view's result).
enum ProjectFocusReason: String, CaseIterable {
    case screenRecording = "screen_recording"
    case noWindow = "no_window"
    case stillHidden = "still_hidden"
    case anotherAppInFront = "another_app_in_front"  // = MCPFocusHandoff.anotherAppInFront: the helper hands off on it
    case stillMinimized = "still_minimized"
    case otherWindowHasKeyboard = "other_window_has_keyboard"
    case otherSpace = "other_space"
}

/// set_view focus=true's answer.
struct ProjectFocusOutcome: Equatable {
    var reason: ProjectFocusReason?
    /// The project of SkyCut's key window; nil while another app is in front.
    var frontmostProjectID: String?
    var windowTitle: String?
    /// The app macOS kept in front (only when it is not SkyCut).
    var frontmostApp: String?
    /// The sheet or panel holding the keyboard (other_window_has_keyboard names it).
    var keyPanel: String?
    var targetInFullScreen = false

    var focused: Bool { reason == nil }

    static func decide(_ facts: ProjectFocusFacts) -> ProjectFocusOutcome {
        ProjectFocusOutcome(
            reason: reason(facts),
            frontmostProjectID: facts.skycutActive ? facts.key?.project : nil,
            windowTitle: facts.skycutActive ? facts.key?.title : nil,
            frontmostApp: facts.skycutActive ? nil : facts.frontmostApp,
            keyPanel: facts.skycutActive ? facts.keyPanel : nil,
            targetInFullScreen: facts.target?.fullScreen ?? false
        )
    }

    /// In this order: what stops everything first, then what the user would see wrong. Focused only when the project's own
    /// window itself is key and shows that project: never another project's window found in its place, never a sheet of it.
    private static func reason(_ facts: ProjectFocusFacts) -> ProjectFocusReason? {
        if facts.recording { return .screenRecording }
        guard let target = facts.target else { return .noWindow }
        if facts.skycutHidden { return .stillHidden }
        guard facts.skycutActive else { return .anotherAppInFront }
        if target.miniaturized { return .stillMinimized }
        // The window is there and not in the Dock: another Space explains why it isn't in front, before any keyboard.
        guard target.onActiveSpace else { return .otherSpace }
        guard target.visible else { return .noWindow }
        guard facts.keyIsTarget, facts.key?.project == facts.targetProject, facts.targetProject != nil else {
            return .otherWindowHasKeyboard
        }
        return nil
    }

    /// The wait after asking for the front stops here: focused, a recording that started meanwhile, macOS evidently declining
    /// (still not active after `activationWait`: a granted request lands within tens of milliseconds), or `settleWait` over
    /// (un-minimizing, a switch of Space).
    static let activationWait: Duration = .milliseconds(750)
    static let settleWait: Duration = .seconds(2)

    static func stopsWaiting(_ outcome: ProjectFocusOutcome, active: Bool, waited: Duration) -> Bool {
        outcome.focused || outcome.reason == .screenRecording || waited >= settleWait || (!active && waited >= activationWait)
    }

    /// One plain sentence the AI passes on.
    var message: String? {
        guard let reason else { return nil }
        switch reason {
        case .screenRecording:
            return "A screen recording is running, so SkyCut stopped bringing the project forward when it saw it (more would be "
                + "recorded); try again after it stops."
        case .noWindow:
            return "SkyCut has no window on screen for this project."
        case .stillHidden:
            return "SkyCut is still hidden; ask the user to click its Dock icon."
        case .anotherAppInFront:
            return "macOS kept \(frontmostApp ?? "another app") in front; ask the user to click SkyCut's window or its Dock icon."
        case .stillMinimized:
            return "The project's window is still minimized; ask the user to click it in the Dock."
        case .otherWindowHasKeyboard:
            if let keyPanel {
                let panel = keyPanel.isEmpty ? "an open panel" : "its \"\(keyPanel)\" panel"
                return "SkyCut is in front, but \(panel) holds the keyboard; ask the user to finish or close it there."
            }
            let window = windowTitle.flatMap { $0.isEmpty ? nil : "its window \"\($0)\"" } ?? "another of its windows"
            return "SkyCut is in front, but \(window) kept the keyboard (often an open dialog); ask the user to finish it there."
        case .otherSpace:
            return "SkyCut is in front with this window, but it is on another Space\(targetInFullScreen ? " (in full screen)" : ""); "
                + "ask the user to switch to it."
        }
    }

    var json: [String: JSONValue] {
        var object: [String: JSONValue] = [
            "focused": .bool(focused),
            "frontmost_project_id": frontmostProjectID.map(JSONValue.string) ?? .null,
            "window_title": windowTitle.map(JSONValue.string) ?? .null
        ]
        if let reason { object["reason"] = .string(reason.rawValue) }
        if let message { object["message"] = .string(message) }
        if let frontmostApp { object["frontmost_app"] = .string(frontmostApp) }
        return object
    }
}

/// Whether the main window still exists, for set_view focus=true (Codex CXFOCUS1R2 finding 4). AppKit's `canBecomeMain` is
/// true only for a visible window, and a minimized window is not visible (it is in the Dock), so it cannot tell a minimized
/// main window from a closed one; `isMiniaturized` can. A window object AppKit still lists that is neither visible nor
/// minimized has been closed (measured: a closed window whose object is kept stays in `NSApp.windows`). Only `gone` takes
/// the reopen path; a minimized one is brought back from the Dock.
enum MainWindowPresence: Equatable {
    case open, minimized, gone

    static func of(listed: Bool, visible: Bool, miniaturized: Bool) -> MainWindowPresence {
        guard listed else { return .gone }
        if miniaturized { return .minimized }
        return visible ? .open : .gone
    }
}

/// set_view's arguments, judged before the router resolves the project (FOCUS1 fix round 1, Codex CXFOCUS1 finding 1): a call
/// that can only be refused must not claim a project first, or the session's default moves and the next call without
/// `project` edits another project. A focus request only shows a project: the router resolves it without claiming it.
enum ProjectFocusRequest {
    /// Why set_view refuses these arguments (nil: it may go ahead), read the way the tool reads them.
    static func problem(_ args: AIToolArguments) -> String? {
        do {
            guard let mode = try args.choice("mode", from: ["visible", "background"]) else {
                return "mode is required: visible or background."
            }
            guard try args.bool("focus") == true else { return nil }
            return problem(mode: mode, project: try args.string("project"))
        } catch let error as AIToolError {
            return error.message
        } catch {
            return "set_view could not read its arguments: \(error)"
        }
    }

    /// focus=true needs mode=visible and a named project (the router then checks the project is not another session's).
    static func problem(mode: String, project: String?) -> String? {
        guard mode == "visible" else { return "focus=true needs mode=visible: a background project has no window to bring forward." }
        guard let project, !project.isEmpty else {
            return "focus=true needs project: the id of the project the user wants to look at (get_status lists them)."
        }
        return nil
    }

    /// A focus request: it shows a project and never claims it (calls without `project` keep going where they went).
    static func isFocus(_ tool: MCPToolName, _ args: AIToolArguments) -> Bool {
        tool == .setView && (try? args.bool("focus")) == true
    }
}

/// get_status's two answers (beside `project`, this call's own project).
enum ProjectFrontReport {
    /// What the user is looking at: the app in front, whether that is SkyCut, and SkyCut's front project window (its key
    /// window while SkyCut is active, otherwise its front-most project window on this Space, behind that app).
    static func frontmost(_ facts: ProjectFocusFacts) -> JSONValue {
        let window = facts.skycutHidden ? nil : facts.skycutActive ? facts.key : facts.front
        var object: [String: JSONValue] = [
            "skycut_active": .bool(facts.skycutActive),
            "project": window?.project.map(JSONValue.string) ?? .null,
            "window_title": window.map { JSONValue.string($0.title) } ?? .null
        ]
        if let app = facts.frontmostApp { object["app"] = .string(app) }
        if facts.skycutHidden { object["skycut_hidden"] = true }
        return .object(object)
    }

    /// Where a call without `project` goes for this session (AIProjectTargeting decides it the way the router does):
    /// project null, with the refusal such a call would get, when it would be refused.
    static func editingTarget(
        _ decision: AIProjectTargeting.Decision, describe: (String) -> (name: String, shownIn: String)?
    ) -> JSONValue {
        switch decision {
        case .use(let id), .adopt(let id):
            guard let project = describe(id) else { return ["project": .null] }
            return ["project": .string(id), "name": .string(project.name), "shown_in": .string(project.shownIn)]
        case .refuse(let text):
            return ["project": .null, "refusal": .string(text)]
        }
    }
}
