#!/usr/bin/env bash
# A section of scripts/check-mcp.sh (sourced by it, not run alone): set_view focus=true is the only AI call that takes the
# front, and only the way the rule says (user, 2026-12-11; docs/architecture/open-projects.md "Focus", ai-control-mcp.md
# section 4 item 70). The pure values are in checks/MCP/ProjectFocusChecks.swift, the real App in the MCP end-to-end suite
# (scripts/gui-smoke/e2e/project_focus.py). This scans the production wiring:
#  - the AI files ask macOS for the front in two places only (AIProjectFocus at the user's request, AITranslationReadiness for
#    the system's download dialog), never with the deprecated activate(ignoringOtherApps:); ProjectFront only reads;
#  - AIProjectFocus checks the request first, then the screen recording before it moves or activates anything, and waits
#    for the check with Task.sleep (the main thread keeps running);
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
CONNECTION="Sources/SrtFlowMCP/AppConnection.swift"
HANDOFF="Sources/SrtFlowMCP/ActivationHandoff.swift"
for file in "${FOCUS}" "${FRONT}" "${PROJECT_TOOLS}" "${CONNECTION}" "${HANDOFF}" Sources/SrtFlow/AIToolRouter.swift; do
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

# 2. AIProjectFocus: the request, then the recording, then the window and the front; the check never blocks.
REQUEST_AT="$(focus_line 'ProjectFocusRequest\.problem\(' "${FOCUS}")"
FOCUS_CALL_AT="$(focus_line 'try await focus\(project\)' "${FOCUS}")"
# The guard reads the coordinator unless the GUI check passes a recording in.
RECORDING_AT="$(focus_line 'guard !\(recording \?\? ScreenRecordingCoordinator\.shared\.isBusy\) else \{' "${FOCUS}")"
FIRST_MOVE_AT="$(focus_line 'unhideWithoutActivation|AIViewPlacement\.place\(|NSApp\.activate\(|OpenProjects\.shared\.focus\(' "${FOCUS}")"
if [ -z "${REQUEST_AT}" ] || [ -z "${FOCUS_CALL_AT}" ] || [ "${REQUEST_AT}" -gt "${FOCUS_CALL_AT}" ]; then
  focus_fail "${FOCUS}: focus=true is checked (mode=visible, a named project) before anything moves"
fi
if [ -z "${RECORDING_AT}" ] || [ -z "${FIRST_MOVE_AT}" ] || [ "${RECORDING_AT}" -gt "${FIRST_MOVE_AT}" ]; then
  focus_fail "${FOCUS}: during a screen recording (ScreenRecordingCoordinator.shared.isBusy) nothing may move or activate (the guard is at ${RECORDING_AT:-?}, the first move at ${FIRST_MOVE_AT:-?})"
fi
if [ "$(focus_count 'try await Task\.sleep\(' "${FOCUS}")" -lt 1 ] || [ -n "$(focus_code 'Thread\.sleep|usleep\(|DispatchSemaphore|\.wait\(timeout' "${FOCUS}")" ]; then
  focus_fail "${FOCUS}: the check waits with Task.sleep, never blocking the main thread"
fi

# 3. set_view, get_status, the router.
SET_VIEW_FOCUS_AT="$(focus_line 'if try args\.bool\("focus"\) == true \{ return try await AIProjectFocus\.setView\(args, mode: mode, project: project\) \}' "${PROJECT_TOOLS}")"
DEFAULT_VIEW_AT="$(focus_line 'setDefaultViewMode\(mode, session: session\)' "${PROJECT_TOOLS}")"
if [ -z "${SET_VIEW_FOCUS_AT}" ] || [ -z "${DEFAULT_VIEW_AT}" ] || [ "${SET_VIEW_FOCUS_AT}" -gt "${DEFAULT_VIEW_AT}" ]; then
  focus_fail "${PROJECT_TOOLS}: set_view hands focus=true to AIProjectFocus before it changes the session's default view"
fi
if [ "$(focus_count 'result\.merge\(AIProjectFocus\.statusJSON\(context: AICallContext\.current\)\)' "${PROJECT_TOOLS}")" -ne 1 ]; then
  focus_fail "${PROJECT_TOOLS}: get_status reports editing_target and frontmost from AIProjectFocus.statusJSON, once"
fi
if [ "$(focus_count 'remembered: call\.request\.project\)' Sources/SrtFlow/AIToolRouter.swift)" -ne 1 ]; then
  focus_fail "Sources/SrtFlow/AIToolRouter.swift: the call's context carries the project the helper remembers (editing_target)"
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
echo "   ✓ only set_view focus=true and the download dialog ask for the front; request, then recording, then the window; the check"
echo "     sleeps with Task.sleep; set_view / get_status / router wired; the helper hands off once with open -b from openTool"
