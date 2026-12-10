"""set_view focus=true in the real App through the real helper (docs/architecture/open-projects.md "Focus").

It takes the front and the keyboard, so it runs only where scripts/check-e2e.sh sets SRTFLOW_E2E_TAKE_FOCUS=1: CI's
graphical runner, where nobody uses the Mac. There the helper's real Launch Services hand-off is on for the staged App
(SRTFLOW_MCP_OPEN=/usr/bin/open, the bundle registered for the run). Whether macOS grants the front depends on the
runner (on 2026-12-11 its macOS 26 kept an app named Accessibility in front and declined SkyCut's own request), so the
step does not require a grant: it requires that SkyCut's answer matches Launch Services' own view of the app in front
(`lsappinfo`, independent of SkyCut), that the background project got its window either way, and it prints the outcome.
"""

import os
import re
import subprocess


def focus_enabled():
    return os.environ.get("SRTFLOW_E2E_TAKE_FOCUS") == "1"


def helper_environment():
    """The helper's hand-off with the real open, for the staged App only (MCPFocusHandoff.openTool takes it)."""
    return {"SRTFLOW_MCP_OPEN": "/usr/bin/open"} if focus_enabled() else {}


def launch_services_front():
    """The bundle id and name of the app in front, as Launch Services has it (not as SkyCut reads it)."""
    def ask(*arguments):
        return subprocess.run(["/usr/bin/lsappinfo", *arguments], capture_output=True, text=True, timeout=10,
                              check=True).stdout.strip()
    asn = ask("front")
    values = {}
    for key in ("bundleid", "name"):
        found = re.findall(r'"[^"]+"="([^"]*)"', ask("info", "-only", key, asn))
        values[key] = found[0] if found else None
    assert values["bundleid"] or values["name"], f"lsappinfo named no app in front ({asn})"
    return values["bundleid"], values["name"]


def check_focus(session, bundle_id):
    """Refusals first; then the background project focused, and SkyCut's answer checked against Launch Services."""
    project = session.project
    for refused in ({"mode": "background", "project": project, "focus": True}, {"mode": "visible", "focus": True}):
        data, error, _ = session.client.call_with_content("set_view", refused, timeout=30)
        assert error and "focus=true needs" in str(data), f"set_view {refused} must be refused before anything moves: {data}"
    focused = session.edit("set_view", mode="visible", focus=True)
    session.view = "focused"
    front_id, front_name = launch_services_front()
    status = session.call("get_status")
    front = status["frontmost"]
    if focused["focused"]:
        assert front_id == bundle_id, f"SkyCut says focused, Launch Services has {front_name} ({front_id}) in front: {focused}"
        assert focused["frontmost_project_id"] == project and isinstance(focused["window_title"], str), focused
        assert front["skycut_active"] is True and front["project"] == project, f"get_status frontmost: {front}"
    else:
        assert front_id != bundle_id, f"SkyCut says another app is in front, Launch Services has SkyCut: {focused}"
        assert focused["reason"] == "another_app_in_front" and focused["frontmost_project_id"] is None, focused
        assert focused.get("frontmost_app") == front_name, f"SkyCut names {focused.get('frontmost_app')}, Launch Services {front_name}"
        assert front["skycut_active"] is False and front.get("app") == front_name, f"get_status frontmost: {front}"
    row, = [item for item in status["projects"] if item["id"] == project]
    assert row["shown_in"] == "own window" and row["view"] == "visible", f"the project did not get its window: {row}"
    assert status["editing_target"]["project"] == project, f"get_status editing_target: {status['editing_target']}"
    outcome = "granted" if focused["focused"] else f"declined, {front_name} kept in front"
    print(f"MCP project focus: {project} {outcome} (Launch Services agrees); {focused}; frontmost {front}", flush=True)
