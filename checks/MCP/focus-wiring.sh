#!/usr/bin/env bash
# A section of scripts/check-mcp.sh (sourced by it, not run alone): set_view focus=true is the only AI call that takes the
# front, and only the way the rule says (user, 2026-12-11; docs/architecture/open-projects.md "Focus", ai-control-mcp.md
# section 4 item 70). The pure values are in checks/MCP/ProjectFocusChecks.swift, the routing through the real router in
# checks/LookJobs/FocusRoutingChecks.swift, the real App in the MCP end-to-end suite (scripts/gui-smoke/e2e/project_focus.py).
# This scans the production wiring:
#  - the AI files ask macOS for the front in two places only (AIProjectFocus at the user's request, AITranslationReadiness for
#    the system's download dialog), never with the deprecated activate(ignoringOtherApps:); ProjectFront only reads;
#  - the router judges set_view's arguments before it resolves (and may claim) the project, resolves a focus request without
#    claiming it and returns no stamp for it (Codex CXFOCUS1 finding 1: a refused or a shown project moved the default);
#  - AIProjectFocus asks about a screen recording before every move and in the wait (finding 2), takes the main window by
#    its own identity, never AIEditorPresenter.mainWindow()'s fallback (finding 3), and waits with Task.sleep;
#  - set_view sends focus=true there before it touches the session's default view; get_status merges editing_target and
#    frontmost from there; the router hands the remembered project to the call's context;
#  - the helper hands off only on MCPFocusHandoff.wants, once, with `open -b` (never -g, never a path), and the `open` comes
#    only from MCPFocusHandoff.openTool (a test App never gets the real one).

echo "==> Focus: set_view focus=true is the only AI call that takes the front, at the user's request"
FOCUS_FAILED=0
focus_fail() {
  echo "✗ $1" >&2
  FOCUS_FAILED=1
}
FOCUS="Sources/SrtFlow/AIProjectFocus.swift"
FRONT="Sources/SrtFlow/ProjectFront.swift"
PROJECT_TOOLS="Sources/SrtFlow/AIProjectTools.swift"
FOCUS_ROUTER="Sources/SrtFlow/AIToolRouter.swift"
SESSIONS="Sources/SrtFlow/AIProjectSessions.swift"
CONNECTION="Sources/SrtFlowMCP/AppConnection.swift"
HANDOFF="Sources/SrtFlowMCP/ActivationHandoff.swift"
for file in "${FOCUS}" "${FRONT}" "${PROJECT_TOOLS}" "${FOCUS_ROUTER}" "${SESSIONS}" "${CONNECTION}" "${HANDOFF}"; do
  [ -f "${file}" ] || focus_fail "${file} is missing: renamed? Change this scan (an empty scan passes everything)"
done
# Code lines only (a comment may name the call).
focus_code() { grep -nE -- "$1" "$2" | grep -vE '^[0-9]+:[[:space:]]*//' || true; }
focus_line() { focus_code "$1" "$2" | head -n 1 | cut -d: -f1; }
focus_count() { focus_code "$1" "$2" | grep -c . || true; }

# 1. Who asks macOS for the front.
ACTIVATING="$(for file in Sources/SrtFlow/AI*.swift; do
  if [ -n "$(focus_code 'NSApp\.activate\(|\.activate\(options|\.activate\(from:|yieldActivation' "${file}")" ]; then echo "${file}"; fi
done)"
if [ "${ACTIVATING}" != "$(printf '%s\n%s' "${FOCUS}" Sources/SrtFlow/AITranslationReadiness.swift)" ]; then
  focus_fail "AI files that ask macOS for the front: ${ACTIVATING:-none}. Only ${FOCUS} (set_view focus=true) and AITranslationReadiness.swift (the download dialog) may"
fi
if [ "$(focus_count 'NSApp\.activate\(\)' "${FOCUS}")" -ne 1 ]; then
  focus_fail "${FOCUS} asks for the front exactly once, with NSApp.activate()"
fi
STALE="$(grep -lE 'activate\(ignoringOtherApps' Sources/SrtFlow/AI*.swift || true)"
[ -z "${STALE}" ] || focus_fail "${STALE}: activate(ignoringOtherApps:) is deprecated and stopped activating on macOS 27; use NSApp.activate()"
if [ -n "$(focus_code 'activate\(|makeKey|orderFront|deminiaturize|unhide|miniaturize\(' "${FRONT}")" ]; then
  focus_fail "${FRONT} only reads what is in front: it never moves a window or activates anything"
fi

# 2. AIProjectFocus: the request, then a recording check before every move, the main window by identity, a non-blocking wait.
REQUEST_AT="$(focus_line 'ProjectFocusRequest\.problem\(mode:' "${FOCUS}")"
PERFORM_AT="$(focus_line 'try await perform\(project\)' "${FOCUS}")"
if [ -z "${REQUEST_AT}" ] || [ -z "${PERFORM_AT}" ] || [ "${REQUEST_AT}" -gt "${PERFORM_AT}" ]; then
  focus_fail "${FOCUS}: focus=true is checked (mode=visible, a named project) before anything moves"
fi
# Every move in focus() comes right after a recording check (a function: no heredoc inside a command substitution).
focus_moves() {
  python3 -I - "${FOCUS}" <<'PYTHON'
import sys
lines = [line.strip() for line in open(sys.argv[1], encoding="utf-8")]
start = next((i for i, line in enumerate(lines) if line.startswith("static func focus(")), None)
end = next((i for i, line in enumerate(lines) if line.startswith("private static func answer(")), None)
if start is None or end is None or end <= start:
    print("focus() or answer() not found: renamed? Change this scan")
    sys.exit(0)
body = [(i + 1, line) for i, line in enumerate(lines[start:end], start) if line and not line.startswith("//")]
stop = "if let stop = stopped() { return stop }"
moves = ("NSApp.unhideWithoutActivation()", "reopenMainWindow()", "AIViewPlacement.place(", "NSApp.activate()",
         "window.deminiaturize(nil)")
problems, last = [], None
for number, line in body:
    if line == stop:
        last = "stop"
    elif any(move in line for move in moves):
        if last != "stop":
            problems.append(f"line {number} moves with no recording check right before it: {line}")
        last = "move"
deminiaturize = [n for n, line in body if "window.deminiaturize(nil)" in line]
key = [n for n, line in body if line == "window.makeKeyAndOrderFront(nil)"]
if len(deminiaturize) != 1 or len(key) != 1 or key[0] != deminiaturize[0] + 1:
    problems.append("the project window is made key right after it is brought back from the Dock, once")
if sum(1 for _, line in body if line == stop) < 7:
    problems.append("fewer than seven recording checks in focus()")
# The reopen wait asks about a recording each round and once more at its end (CXFOCUS1R2 finding 3).
wait = ["while ProjectFront.mainWindow() == nil, ContinuousClock.now < deadline {", stop,
        "try await Task.sleep(for: .milliseconds(50))", "}", stop, "guard ProjectFront.mainWindow() != nil else { return answer(project) }"]
texts = [line for _, line in body]
if not any(texts[i:i + len(wait)] == wait for i in range(len(texts))):
    problems.append("the reopen wait checks for a recording each round and at its end")
print("\n".join(problems))
PYTHON
}
MOVES_OUT="$(focus_moves)"
[ -z "${MOVES_OUT}" ] || focus_fail "${FOCUS}: a screen recording stops focus before every move (CXFOCUS1 finding 2): ${MOVES_OUT}"
if [ "$(focus_count 'let recordingNow = recording \?\? \{ ScreenRecordingCoordinator\.shared\.isBusy \}' "${FOCUS}")" -ne 1 ] \
   || [ "$(focus_count 'facts\.recording = recording\(\)' "${FOCUS}")" -ne 1 ] \
   || [ "$(focus_count 'ProjectFocusOutcome\.stopsWaiting\(' "${FOCUS}")" -ne 1 ]; then
  focus_fail "${FOCUS}: the recording is the coordinator's unless a check passes one, and the wait asks it again each time"
fi
if [ -n "$(focus_code 'AIEditorPresenter\.mainWindow\(|OpenProjects\.shared\.focus\(' "${FOCUS}")" ] \
   || [ -n "$(focus_code 'AIEditorPresenter\.mainWindow\(' "${FRONT}")" ] \
   || [ "$(focus_count 'AIEditorPresenter\.isMainWindow\(' "${FRONT}")" -lt 2 ] \
   || [ -n "$(focus_code 'canBecomeMain' "${FRONT}")" ] || [ "$(focus_count 'MainWindowPresence\.of\(' "${FRONT}")" -ne 1 ]; then
  focus_fail "${FOCUS} / ${FRONT}: the main window only by its own identity, never mainWindow()'s fallback (CXFOCUS1 finding 3), and a minimized one counts as there (MainWindowPresence, not canBecomeMain: CXFOCUS1R2 finding 4)"
fi
if [ "$(focus_count 'try await Task\.sleep\(' "${FOCUS}")" -lt 1 ] || [ -n "$(focus_code 'Thread\.sleep|usleep\(|DispatchSemaphore|\.wait\(timeout' "${FOCUS}")" ]; then
  focus_fail "${FOCUS}: the check waits with Task.sleep, never blocking the main thread"
fi

# 3. The router judges set_view before it resolves the project, and a focus request claims nothing; set_view, get_status.
VALIDATE_AT="$(focus_line 'if call\.tool == \.setView, let problem = ProjectFocusRequest\.problem\(call\.arguments\) \{' "${FOCUS_ROUTER}")"
TARGET_AT="$(focus_line 'switch sessions\.target\(' "${FOCUS_ROUTER}")"
if [ -z "${VALIDATE_AT}" ] || [ -z "${TARGET_AT}" ] || [ "${VALIDATE_AT}" -gt "${TARGET_AT}" ]; then
  focus_fail "${FOCUS_ROUTER}: set_view's arguments are judged before the project is resolved (a refused call must claim nothing)"
fi
if [ "$(focus_count 'let showsOnly = ProjectFocusRequest\.isFocus\(call\.tool, call\.arguments\)' "${FOCUS_ROUTER}")" -ne 1 ] \
   || [ "$(focus_count 'claims: !showsOnly' "${FOCUS_ROUTER}")" -ne 1 ] \
   || [ "$(focus_count 'let stamp = outcome\.failed \|\| showsOnly \? nil' "${FOCUS_ROUTER}")" -ne 1 ] \
   || [ "$(focus_count 'if case \.adopt = decision, claims \{ own\(project, session: session, client: client\) \}' "${SESSIONS}")" -ne 1 ]; then
  focus_fail "${FOCUS_ROUTER} / ${SESSIONS}: a focus request resolves its project without claiming it and returns no stamp"
fi
SET_VIEW_FOCUS_AT="$(focus_line 'if try args\.bool\("focus"\) == true \{ return try await AIProjectFocus\.setView\(args, mode: mode, project: project\) \}' "${PROJECT_TOOLS}")"
DEFAULT_VIEW_AT="$(focus_line 'setDefaultViewMode\(mode, session: session\)' "${PROJECT_TOOLS}")"
if [ -z "${SET_VIEW_FOCUS_AT}" ] || [ -z "${DEFAULT_VIEW_AT}" ] || [ "${SET_VIEW_FOCUS_AT}" -gt "${DEFAULT_VIEW_AT}" ]; then
  focus_fail "${PROJECT_TOOLS}: set_view hands focus=true to AIProjectFocus before it changes the session's default view"
fi
if [ "$(focus_count 'result\.merge\(AIProjectFocus\.statusJSON\(context: AICallContext\.current\)\)' "${PROJECT_TOOLS}")" -ne 1 ]; then
  focus_fail "${PROJECT_TOOLS}: get_status reports editing_target and frontmost from AIProjectFocus.statusJSON, once"
fi
if [ "$(focus_count 'remembered: call\.request\.project\)' "${FOCUS_ROUTER}")" -ne 1 ]; then
  focus_fail "${FOCUS_ROUTER}: the call's context carries the project the helper remembers (editing_target)"
fi

# 4. The helper's hand-off.
if [ "$(focus_count 'MCPFocusHandoff\.wants\(tool: tool, arguments: arguments, result: result\)' "${CONNECTION}")" -ne 1 ] \
   || [ "$(focus_count 'forward\(tool: tool, arguments: arguments, client: client\)' "${CONNECTION}")" -ne 2 ]; then
  focus_fail "${CONNECTION}: a call is sent once, and once more only after a hand-off MCPFocusHandoff.wants asked for"
fi
if [ "$(focus_count 'MCPFocusHandoff\.openTool\(insideApp: appURL != nil, environment: environment\)' "${CONNECTION}")" -ne 1 ] \
   || [ -n "$(focus_code '/usr/bin/open' "${HANDOFF}")" ]; then
  focus_fail "${CONNECTION} / ${HANDOFF}: the hand-off's open comes only from MCPFocusHandoff.openTool (a test App never gets the real one)"
fi
if [ "$(focus_count 'process\.arguments = \["-b", bundleIdentifier\]' "${HANDOFF}")" -ne 1 ] || [ -n "$(focus_code '"-g"|"-a"' "${HANDOFF}")" ]; then
  focus_fail "${HANDOFF}: the hand-off opens the running SkyCut by bundle id (-b), never in the background (-g) or by path (-a)"
fi
if [ "${FOCUS_FAILED}" -ne 0 ]; then
  exit 1
fi
echo "   ✓ only set_view focus=true and the download dialog ask for the front; the router judges it before resolving and claims"
echo "     nothing for it; a recording check before every move and in the wait; the main window by identity; the helper hands off once"
