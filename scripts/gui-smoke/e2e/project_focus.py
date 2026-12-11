"""set_view focus=true in the real App through the real helper (docs/architecture/open-projects.md "Focus").

It takes the front and the keyboard, so it runs only on a GitHub-hosted runner, where nobody uses the Mac:
scripts/check-e2e.sh, the launcher (launch.focus_allowed) and `focus_enabled` here each check it. There the helper's Launch
Services hand-off runs
through a wrapper (`SRTFLOW_MCP_OPEN`). Launch Services never finds an app under /tmp by bundle id (measured 2026-12-11:
`lsregister -f`, then -10814; `open -b` failed so in CI runs 2 and 3), and the suite's App must live under /tmp, so the
wrapper opens the staged App by its path when the helper asks for the staged App's id, only while Launch Services lists
that App as running (never a second instance), refuses anything else, and logs what the helper asked and what `open`
answered: a "started" line before `open`, the result after it. Whether macOS grants the front depends on the runner (its macOS 26 kept an app named Accessibility in front and
declined SkyCut's own request), so the step does not require a grant: `judge` requires SkyCut's answer to match Launch
Services' own view of the app in front (`lsappinfo`, independent of SkyCut), the hand-off to have reached Launch Services
when the helper had to hand off, every hand-off to have finished (one that never wrote its result, e.g. an `open` that hung
past the helper's 5 s bound, is red whatever the final focus), the project's own window and the session's editing target. `judge` and the parses are
pure: checks/E2E/Harness.py feeds them canned answers.
"""

import os
from pathlib import Path
import plistlib
import re
import shlex
import subprocess


def focus_enabled():
    """The launcher sets both only on a GitHub-hosted runner (launch.focus_allowed); either missing: the step is skipped."""
    return os.environ.get("SRTFLOW_E2E_TAKE_FOCUS") == "1" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"


def open_log(root):
    return Path(root) / "focus-open.log"


def bundle_identifier(bundle):
    return plistlib.loads((Path(bundle) / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"]


def helper_environment(bundle):
    """The helper's hand-off through the logging wrapper (MCPFocusHandoff.openTool takes SRTFLOW_MCP_OPEN); none off CI."""
    if not focus_enabled():
        return {}
    bundle = Path(bundle)
    log, wrapper = open_log(bundle.parent), bundle.parent / "focus-open"
    wrapper.write_text(f"""#!/bin/sh
# The helper's Launch Services hand-off in the e2e focus step (scripts/gui-smoke/e2e/project_focus.py). Launch Services never
# finds an app under /tmp by bundle id, so the staged App's id is opened by its path, only while Launch Services lists it as
# running (never a second instance); anything else is refused. Logs each attempt before open and what open answered after.
log={shlex.quote(str(log))}
printf 'started %s\\n' "$*" >>"$log"
if [ "$#" -eq 2 ] && [ "$1" = -b ] && [ "$2" = {shlex.quote(bundle_identifier(bundle))} ]; then
  case "$(/usr/bin/lsappinfo find "bundleid=$2")" in
    ASN:*) /usr/bin/open {shlex.quote(str(bundle))} 2>>"$log.err"; status=$? ;;
    *) echo "the staged App is not running under Launch Services: not opened" >>"$log.err"; status=97 ;;
  esac
else
  echo "refused: the hand-off asked for something other than the staged App" >>"$log.err"
  status=98
fi
printf '%s -> %s\\n' "$*" "$status" >>"$log"
exit "$status"
""")
    wrapper.chmod(0o755)
    return {"SRTFLOW_MCP_OPEN": str(wrapper)}


def parse_open_log(text):
    """The wrapper's attempts in order: (what the helper asked, open's exit status). The status is None while an attempt has
    no result line (it never finished) and "unmatched" for a line that belongs to no attempt."""
    attempts = []
    for line in filter(str.strip, text.splitlines()):
        if line.startswith("started "):
            attempts.append([line[len("started "):], None])
            continue
        match = re.fullmatch(r"(.*) -> (-?[0-9]+)", line)
        pending = next((attempt for attempt in reversed(attempts) if match and attempt[0] == match.group(1)
                        and attempt[1] is None), None)
        if pending is None:
            attempts.append([line, "unmatched"])
        else:
            pending[1] = int(match.group(2))
    return [tuple(attempt) for attempt in attempts]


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


def judge(focused, status, front, bundle_id, project, handoffs):
    """What is wrong with SkyCut's focus answer and get_status, against Launch Services' view of the app in front and the
    helper's hand-offs as the wrapper logged them (pure)."""
    front_id, front_name = front
    shown = status.get("frontmost", {})
    problems = []
    # The helper hands off once when SkyCut answers another_app_in_front; a hand-off that never reached Launch Services
    # (open failed, refused, not the staged App) means the step did not test it: red, never a pass.
    for asked, code in handoffs:
        if code is None:
            problems.append(f"the helper's hand-off never finished: {asked} has no result (open hung past the helper's bound?)")
        elif asked != f"-b {bundle_id}" or code != 0:
            problems.append(f"the helper's hand-off did not reach Launch Services: {asked} -> {code}")
    if len(handoffs) > 1:
        problems.append(f"the helper handed off {len(handoffs)} times, at most once per call")
    if focused.get("focused") is True:
        if front_id != bundle_id:
            problems.append(f"SkyCut says focused, Launch Services has {front_name} ({front_id}) in front")
        if focused.get("frontmost_project_id") != project or not isinstance(focused.get("window_title"), str):
            problems.append(f"a focused answer names {focused.get('frontmost_project_id')}, not {project}, or no window title")
        if shown.get("skycut_active") is not True or shown.get("project") != project:
            problems.append(f"get_status frontmost disagrees with the focus: {shown}")
    elif focused.get("focused") is False:
        if not handoffs:
            problems.append("SkyCut stayed behind and the helper never handed off to Launch Services")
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


def check_focus(session, bundle):
    """Refusals first; then the background project focused, and SkyCut's answer checked against Launch Services."""
    project = session.project
    for refused in ({"mode": "background", "project": project, "focus": True}, {"mode": "visible", "focus": True}):
        data, error, _ = session.client.call_with_content("set_view", refused, timeout=30)
        assert error and "focus=true needs" in str(data), f"set_view {refused} must be refused before anything moves: {data}"
    focused = session.edit("set_view", mode="visible", focus=True)
    session.view = "focused"
    front = launch_services_front()
    status = session.call("get_status")
    log = open_log(Path(bundle).parent)
    handoffs = parse_open_log(log.read_text()) if log.is_file() else []
    errors = Path(f"{log}.err").read_text().strip() if Path(f"{log}.err").is_file() else ""
    problems = judge(focused, status, front, bundle_identifier(bundle), project, handoffs)
    assert not problems, (f"set_view focus=true: {problems}; answer {focused}; get_status frontmost {status.get('frontmost')}"
                          f"{f'; open said: {errors}' if errors else ''}")
    handoff = "; ".join(f"{asked} -> {code}" for asked, code in handoffs) or "not needed"
    outcome = "granted" if focused["focused"] else f"declined, {front[1]} kept in front"
    print(f"MCP project focus: {project} {outcome} (Launch Services agrees); helper's hand-off: {handoff}; {focused}; "
          f"frontmost {status['frontmost']}", flush=True)
