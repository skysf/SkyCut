"""set_view focus=true in the real App through the real helper (docs/architecture/open-projects.md "Focus").

It takes the front and the keyboard, so it runs only where scripts/check-e2e.sh sets SRTFLOW_E2E_TAKE_FOCUS=1: CI's
graphical runner, where nobody uses the Mac. SkyCut asks macOS for the front itself here; the helper's Launch Services
hand-off is off for this staged App (MCPFocusHandoff.openTool) and stays a manual item.
"""

import os


def focus_enabled():
    return os.environ.get("SRTFLOW_E2E_TAKE_FOCUS") == "1"


def check_focus(session):
    """The background project gets a window, SkyCut the front and the window the keyboard, and SkyCut's own check says so."""
    project = session.project
    for refused in ({"mode": "background", "project": project, "focus": True}, {"mode": "visible", "focus": True}):
        data, error, _ = session.client.call_with_content("set_view", refused, timeout=30)
        assert error and "focus=true needs" in str(data), f"set_view {refused} must be refused before anything moves: {data}"
    focused = session.edit("set_view", mode="visible", focus=True)
    session.view = "focused"
    assert focused["focused"] is True and focused["frontmost_project_id"] == project, f"set_view focus=true: {focused}"
    assert isinstance(focused["window_title"], str) and "reason" not in focused, f"set_view focus=true: {focused}"
    status = session.call("get_status")
    front, target = status["frontmost"], status["editing_target"]
    assert front["skycut_active"] is True and front["project"] == project, f"get_status frontmost: {front}"
    assert target["project"] == project, f"get_status editing_target: {target}"
    print(f"MCP project focus: {project} focused {focused}; get_status frontmost {front}, editing_target {target}",
          flush=True)
