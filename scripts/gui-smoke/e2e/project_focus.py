"""set_view focus=true in the real App through the real helper (docs/architecture/open-projects.md "Focus").

It takes the front and the keyboard, so it runs only where scripts/check-e2e.sh sets SRTFLOW_E2E_TAKE_FOCUS=1 and the
launcher passes it on: CI's graphical runner, where nobody uses the Mac. There the helper's real Launch Services hand-off is
on for the staged App (the bundle registered for the run), through a wrapper that logs what `open` answered. Whether macOS
grants the front depends on the runner (on 2026-12-11 its macOS 26 kept an app named Accessibility in front and declined
both SkyCut's own request and the hand-off), so the step does not require a grant: `judge` requires SkyCut's answer to match
Launch Services' own view of the app in front (`lsappinfo`, independent of SkyCut), the project's own window and the
session's editing target; the report line says granted or declined and what `open` answered. `judge` and the lsappinfo
parse are pure: checks/E2E/Harness.py feeds them canned answers.
"""

import os
from pathlib import Path
import re
import subprocess


def focus_enabled():
    return os.environ.get("SRTFLOW_E2E_TAKE_FOCUS") == "1"


def open_log(root):
    return Path(root) / "focus-open.log"


def helper_environment(root):
    """The helper's hand-off with the real open, logged (MCPFocusHandoff.openTool takes SRTFLOW_MCP_OPEN); none off CI."""
    if not focus_enabled():
        return {}
    log = open_log(root)
    wrapper = Path(root) / "focus-open"
    wrapper.write_text("#!/bin/sh\n"
                       "# The helper's Launch Services hand-off in the e2e focus step: the real open, then what it answered.\n"
                       f"/usr/bin/open \"$@\" 2>>'{log}.err'\n"
                       "status=$?\n"
                       f"printf '%s -> %s\\n' \"$*\" \"$status\" >>'{log}'\n"
                       "exit \"$status\"\n")
    wrapper.chmod(0o755)
    return {"SRTFLOW_MCP_OPEN": str(wrapper)}


def parse_lsappinfo(output):
    """The value of `lsappinfo info -only <key>` ("key"="value"); None when it has none."""
    found = re.findall(r'"[^"]+"="([^"]*)"', output)
    return found[0] if found else None


def launch_services_front():
    """The bundle id and name of the app in front, as Launch Services has it (not as SkyCut reads it)."""
    def ask(*arguments):
        return subprocess.run(["/usr/bin/lsappinfo", *arguments], capture_output=True, text=True, timeout=10,
                              check=True).stdout.strip()
    asn = ask("front")
    bundle_id, name = (parse_lsappinfo(ask("info", "-only", key, asn)) for key in ("bundleid", "name"))
    assert bundle_id or name, f"lsappinfo named no app in front ({asn})"
    return bundle_id, name


def judge(focused, status, front, bundle_id, project):
    """What is wrong with SkyCut's focus answer and get_status, against Launch Services' view of the app in front (pure)."""
    front_id, front_name = front
    shown = status.get("frontmost", {})
    problems = []
    if focused.get("focused") is True:
        if front_id != bundle_id:
            problems.append(f"SkyCut says focused, Launch Services has {front_name} ({front_id}) in front")
        if focused.get("frontmost_project_id") != project or not isinstance(focused.get("window_title"), str):
            problems.append(f"a focused answer names {focused.get('frontmost_project_id')}, not {project}, or no window title")
        if shown.get("skycut_active") is not True or shown.get("project") != project:
            problems.append(f"get_status frontmost disagrees with the focus: {shown}")
    elif focused.get("focused") is False:
        if front_id == bundle_id:
            problems.append("SkyCut says another app is in front, Launch Services has SkyCut")
        if focused.get("reason") != "another_app_in_front" or focused.get("frontmost_project_id") is not None:
            problems.append(f"a declined answer should say another_app_in_front with no project: {focused}")
        if focused.get("frontmost_app") != front_name:
            problems.append(f"SkyCut names {focused.get('frontmost_app')}, Launch Services {front_name}")
        if shown.get("skycut_active") is not False or shown.get("app") != front_name:
            problems.append(f"get_status frontmost disagrees: {shown}")
    else:
        problems.append(f"the answer says neither focused true nor false: {focused}")
    rows = [item for item in status.get("projects", []) if item.get("id") == project]
    if len(rows) != 1 or rows[0].get("shown_in") != "own window" or rows[0].get("view") != "visible":
        problems.append(f"the project did not get its own window: {rows}")
    if status.get("editing_target", {}).get("project") != project:
        problems.append(f"the session's editing target moved: {status.get('editing_target')}")
    return problems


def check_focus(session, bundle_id, root):
    """Refusals first; then the background project focused, and SkyCut's answer checked against Launch Services."""
    project = session.project
    for refused in ({"mode": "background", "project": project, "focus": True}, {"mode": "visible", "focus": True}):
        data, error, _ = session.client.call_with_content("set_view", refused, timeout=30)
        assert error and "focus=true needs" in str(data), f"set_view {refused} must be refused before anything moves: {data}"
    focused = session.edit("set_view", mode="visible", focus=True)
    session.view = "focused"
    front = launch_services_front()
    status = session.call("get_status")
    problems = judge(focused, status, front, bundle_id, project)
    assert not problems, f"set_view focus=true: {problems}; answer {focused}; get_status frontmost {status.get('frontmost')}"
    log = open_log(root)
    handoff = log.read_text().strip().replace("\n", "; ") if log.is_file() else "not run"
    errors = Path(f"{log}.err").read_text().strip() if Path(f"{log}.err").is_file() else ""
    outcome = "granted" if focused["focused"] else f"declined, {front[1]} kept in front"
    print(f"MCP project focus: {project} {outcome} (Launch Services agrees); helper's open: {handoff}"
          f"{f' ({errors})' if errors else ''}; {focused}; frontmost {status['frontmost']}", flush=True)
