"""Cases for scripts/merge-slot-wait.sh starting the slot (2026-12-05, B97; docs/build/build-and-packaging.md "Merge
slot"). MergeSlotChecks.py runs them with its check().

The script runs under /bin/bash, as CI and the authors run it, with polls 0 seconds apart, against FakeGh.py: a fake gh
that answers each poll from a scenario and puts --jq through the real jq. PATH holds only the fake and the system
folders, so the real gh can't be reached. The script must dispatch merge-slot.yml on main from the second poll on,
only while the pull request is open and labeled, only when no run of the workflow is active (every status but
completed), at most once per call. A failed gh call never dispatches and never changes the exit code (0 merged, 1 sent
back, 2 closed, 3 time limit).
"""
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
WAIT = os.path.join(HERE, "..", "..", "scripts", "merge-slot-wait.sh")
FAKE = os.path.join(HERE, "FakeGh.py")
ACTIVE = ("queued", "in_progress", "waiting", "pending", "requested")  # GitHub's run statuses other than completed
COMMENT = "**Merge slot:** it conflicts with main: merge origin/main into the branch, resolve, push."


def poll(**changes):
    """One poll's answers: open, labeled, no run of the slot active; unless changed."""
    entry = {"state": "OPEN", "labels": ["merge-slot"], "runs": ["completed", "completed"]}
    entry.update(changes)
    return entry


MERGED, CLOSED, SENT_BACK = poll(state="MERGED", labels=[]), poll(state="CLOSED", labels=[]), poll(labels=[])


def run(gh, polls, max_minutes):
    """The wait script for #7 against these polls: (exit code, stdout + stderr, the fake's calls). gh: (the folder
    holding the fake gh, jq's path). One fake for every case: a new executable per case made them nearly three times
    slower on an M1 (11 s against 4 s; macOS appears to check each new executable on its first run)."""
    with tempfile.TemporaryDirectory(prefix="merge-slot-wait-") as tmp:
        scenario, log = os.path.join(tmp, "scenario.json"), os.path.join(tmp, "calls.jsonl")
        with open(scenario, "w", encoding="utf-8") as out:
            json.dump({"pr": "7", "polls": polls, "comments": ["**Merge slot:** merged earlier", COMMENT]}, out)
        env = {"PATH": f"{gh[0]}:/usr/bin:/bin", "HOME": tmp, "FAKE_GH_SCENARIO": scenario, "FAKE_GH_LOG": log,
               "FAKE_GH_JQ": gh[1]}
        try:
            done = subprocess.run(["/bin/bash", WAIT, "7", str(max_minutes), "0"], env=env, cwd=tmp, text=True,
                                  capture_output=True, timeout=60)
            code, output = done.returncode, done.stdout + done.stderr
        except subprocess.TimeoutExpired:
            code, output = "a timeout", ""
        calls = []
        if os.path.exists(log):
            with open(log, encoding="utf-8") as source:
                calls = [json.loads(line) for line in source]
    return code, output, calls


def expect(check, gh, name, polls, code, dispatched, says="", max_minutes=9):
    """The script exits with code, dispatches at exactly these polls, prints says, and makes no call the fake doesn't
    know."""
    got, output, calls = run(gh, polls, max_minutes)
    at = [call["poll"] for call in calls if call["kind"] == "dispatch"]
    odd = [" ".join(call["argv"]) for call in calls if call["kind"] == "unexpected"]
    check(f"wait script: {name}", calls and got == code and at == dispatched and not odd and says in output,
          f"exit {got} (want {code}), dispatched at polls {at} (want {dispatched}), unexpected calls {odd}, "
          f"output {output!r} (want {says!r} in it)")


def cases(check, gh):
    started, failed = "this started one", "starting one failed"
    expect(check, gh, "no run of the slot starts (a merge conflict gets no label run): one dispatch, at the second "
           "poll, and not again in that call", [poll(), poll(), poll(), poll(), MERGED], 0, [2], started)
    expect(check, gh, "a run active at the second poll that ends before the third: the third dispatches",
           [poll(runs=["in_progress"]), poll(runs=["completed", "in_progress"]), poll(), MERGED], 0, [3], started)
    for status in ACTIVE:
        expect(check, gh, f"a {status} run is active, wherever it is in the list: no dispatch",
               [poll(runs=[status]), poll(runs=["completed", status, "completed"]), poll(runs=[status]), MERGED], 0, [])
    expect(check, gh, "no run at all: dispatch", [poll(runs=[]), poll(runs=[]), MERGED], 0, [2], started)
    expect(check, gh, "a failed run list never dispatches", [poll(), poll(runs=None), poll(runs=None), MERGED], 0, [])
    expect(check, gh, "after a failed run list, the next poll that reads no active run dispatches",
           [poll(), poll(runs=None), poll(), MERGED], 0, [3], started)
    expect(check, gh, "a failed pr view never dispatches", [poll(), poll(state_fails=True), MERGED], 0, [])
    expect(check, gh, "a failed first pr view still counts as the first poll",
           [poll(state_fails=True), poll(), MERGED], 0, [2], started)
    expect(check, gh, "a failed dispatch isn't tried again in that call and changes no exit code",
           [poll(), poll(dispatch_fails=True), poll(), poll(), MERGED], 0, [2], failed)
    expect(check, gh, "dispatched, then sent back: exit 1 with the slot's last comment",
           [poll(), poll(), SENT_BACK], 1, [2], COMMENT)
    expect(check, gh, "dispatched, then closed: exit 2", [poll(), poll(), CLOSED], 2, [2], "closed without merging")
    expect(check, gh, "not labeled: exit 1 at once, no dispatch", [SENT_BACK], 1, [], COMMENT)
    expect(check, gh, "the time limit: exit 3 after the first poll, which never dispatches", [poll()], 3, [],
           "run this again", max_minutes=0)
    expect(check, gh, "the time limit after a failed pr view: exit 3", [poll(state_fails=True)], 3, [],
           "run this again", max_minutes=0)


def run_all(check):
    jq = shutil.which("jq") or ("/usr/bin/jq" if os.access("/usr/bin/jq", os.X_OK) else "")
    check("wait script: jq is there to stand in for gh's --jq", jq, "no jq on PATH or at /usr/bin/jq")
    if not jq:
        return
    with tempfile.TemporaryDirectory(prefix="merge-slot-gh-") as folder:
        with open(os.path.join(folder, "gh"), "w", encoding="utf-8") as out:
            out.write(f'#!/bin/sh\nexec {shlex.quote(sys.executable)} -I -B {shlex.quote(FAKE)} "$@"\n')
        os.chmod(os.path.join(folder, "gh"), 0o755)
        cases(check, (folder, jq))
