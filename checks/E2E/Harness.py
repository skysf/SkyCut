"""Exercise E2E job deadlines, live suite output, the home boundary, candidate updates, the focus step's judgement and what the
code-shots scenario accepts as evidence (CodeShotsScenario.py), without launching the App."""

import contextlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts/gui-smoke/e2e"))
from CodeShotsScenario import CodeShotsScenarioChecks  # noqa: F401 (run by unittest.main)
import launch
import project_focus as focus
import reference_edits as edits
import reference_output as output
import run


class RenderJob:
    def __init__(self):
        self.seconds = 0

    def call_with_content(self, tool, arguments, timeout):
        assert tool == "get_job" and arguments["wait_seconds"] <= timeout
        self.seconds += arguments["wait_seconds"]
        status = "done" if self.seconds >= 100 else "running"
        return {"job_id": arguments["job_id"], "status": status, "phase": "rendering"}, False, []

    def call(self, tool, timeout):
        assert tool == "get_status"
        return {"projects": [{"id": "p2", "shown_in": "background (no window)", "view": "background"}]}, False


class HarnessChecks(unittest.TestCase):
    def test_render_can_finish_after_the_old_deadline(self):
        client = RenderJob()
        with patch.object(run.time, "monotonic", lambda: client.seconds), contextlib.redirect_stdout(io.StringIO()):
            job = run.Session(client).job({"job_id": "motion-1"})
        self.assertEqual(job["status"], "done")
        self.assertEqual(client.seconds, 100)

    def test_deadline_keeps_the_last_phase_and_window_state(self):
        client = RenderJob()
        session = run.Session(client)
        with patch.object(run.time, "monotonic", lambda: client.seconds), patch.object(run, "JOB_TIMEOUT", 62), \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as log:
            with self.assertRaisesRegex(TimeoutError, "motion-1.*62s"):
                session.job({"job_id": "motion-1"})
            session.diagnose()
        self.assertEqual(client.seconds, 62)
        self.assertIn("'phase': 'rendering'", log.getvalue())
        self.assertIn("background (no window)", log.getvalue())

    def test_suite_output_streams_while_the_suite_runs(self):
        # A cancelled CI job never reaches the end of supervise(), so only lines already relayed reach its log.
        with tempfile.TemporaryDirectory() as root:
            release = Path(root) / "release"
            suite = ("import pathlib, time\nprint('Waiting for MCP job motion-1', flush=True)\n"
                     f"while not pathlib.Path({str(release)!r}).exists(): time.sleep(0.05)\n")
            captured = io.TextIOWrapper(io.BytesIO(), write_through=True)
            with contextlib.redirect_stdout(captured):
                worker = threading.Thread(target=launch.supervise, args=([sys.executable, "-c", suite], {}, Path(root)),
                                          daemon=True)
                worker.start()
                deadline = time.monotonic() + 10
                while b"motion-1" not in captured.buffer.getvalue() and time.monotonic() < deadline:
                    time.sleep(0.05)
                live = captured.buffer.getvalue()
                release.touch()
                worker.join(timeout=10)
            self.assertIn(b"Waiting for MCP job motion-1", live, "Suite output appeared only after the suite ended")
            self.assertFalse(worker.is_alive())

    def test_reference_waits_for_source_scan_before_placement(self):
        class Session:
            ready = False

            def edit(self, tool, **arguments):
                if tool == "set_canvas":
                    return {}
                if tool == "look":
                    assert arguments == {"file": "amber.mp4", "shots": True, "image": False}
                    return {"job_id": "look-1"}
                assert tool == "add_clips"
                reply = {"added": [{"track": track, "id": f"c{index}"} for index, track in
                                   enumerate(("V1", "V1", "V1", "V2", "V2"), 1)]}
                if self.ready:
                    reply["source_cuts"] = [{"clip": "c1", "source_frame": 58, "frames_after_cut": 2,
                                             "suggested_source_out": 2.417}]
                else:
                    reply["source_cuts_unchecked"] = {"clips": ["c1"]}
                return reply

            def job(self, started):
                if started["job_id"] == "look-1":
                    return {"result": {"job_id": "shots-2"}}
                assert started["job_id"] == "shots-2"
                self.ready = True
                return {"shots": 2}

        self.assertEqual(edits.add_picture(Session()), "c1")

    def test_candidate_keeps_baseline_and_emits_diff(self):
        with tempfile.TemporaryDirectory() as root:
            baseline = Path(root) / "reference_golden.json"
            baseline.write_text(output.encode({"measurement": -12}))
            expected = baseline.read_bytes()
            with patch.object(output, "GOLDEN", baseline), patch.object(output.tempfile, "mkdtemp", return_value=root), \
                    contextlib.redirect_stdout(io.StringIO()):
                paths = output.record_or_compare({"measurement": -2}, update=True)
            self.assertEqual(baseline.read_bytes(), expected)
            candidate, diff = paths
            self.assertEqual(json.loads(candidate.read_text()), {"measurement": -2})
            self.assertIn('-  "measurement": -12', diff.read_text())
            self.assertIn('+  "measurement": -2', diff.read_text())

    def test_delivery_oracle_refuses_a_missing_cut(self):
        source = [-16, -13, -20]
        output.require_voice_band_cut([-13, -22, -17], source)
        with self.assertRaisesRegex(AssertionError, "960 Hz voice cut"):
            output.require_voice_band_cut([-13, -10, -17], source)

    def test_real_home_boundary_denies_writes_and_reports_daemon_artifacts(self):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root).resolve()
            target = home / "outside"
            result = subprocess.run(launch.sandbox_command(home, ["/usr/bin/touch", str(target)]),
                                    env={"LC_ALL": "C"}, text=True, capture_output=True, timeout=10)
            self.assertNotIn("sandbox_apply", result.stderr)
            self.assertIn("Operation not permitted", result.stderr)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(target.exists())
            profile = home / "Library/Preferences/com.srtflow.e2egui123.plist"
            profile.parent.mkdir(parents=True)
            profile.touch()
            with self.assertRaisesRegex(RuntimeError, "real home.*e2egui123"):
                launch.assert_no_home_artifacts(home, "com.srtflow.e2egui123")


class FocusJudgeChecks(unittest.TestCase):
    """The CI-only focus step's judgement against canned answers (Codex CXFOCUS1, Master's call: no extra CI run)."""

    bundle = "com.srtflow.e2e19564.skystudiosmoke"
    handed_off = [(f"-b {bundle}", 0)]
    # CI run 48626068203 (2026-12-11): Launch Services never found the staged App under /tmp by its id.
    run3 = "-b com.srtflow.e2e19564.skystudiosmoke -> 1\n"

    def status(self, active, app, project="p4", shown="own window", target="p4"):
        return {"frontmost": {"app": app, "skycut_active": active, "project": project, "window_title": "Existing 2"},
                "projects": [{"id": "p1", "shown_in": "main window", "view": "visible"},
                             {"id": "p4", "shown_in": shown, "view": "visible"}],
                "editing_target": {"project": target}}

    granted = {"focused": True, "frontmost_project_id": "p4", "window_title": "Existing 2", "view": "visible"}
    declined = {"focused": False, "reason": "another_app_in_front", "frontmost_app": "Accessibility",
                "frontmost_project_id": None, "window_title": None}

    def judge(self, focused, active, app, front, handoffs=(), **status):
        return focus.judge(focused, self.status(active, app, **status), front, self.bundle, "p4", list(handoffs))

    def test_answers_that_match_launch_services_pass(self):
        ours, theirs = (self.bundle, "SkyCutE2E"), ("com.example.ax", "Accessibility")
        self.assertEqual(self.judge(self.granted, True, "SkyCutE2E", ours), [])
        self.assertEqual(self.judge(self.granted, True, "SkyCutE2E", ours, self.handed_off), [])
        self.assertEqual(self.judge(self.declined, False, "Accessibility", theirs, self.handed_off), [])

    def test_a_focus_launch_services_does_not_see_is_caught(self):
        problems = self.judge(self.granted, True, "SkyCutE2E", ("com.example.ax", "Accessibility"))
        self.assertTrue(any("Launch Services has Accessibility" in problem for problem in problems), problems)

    def test_a_refusal_while_skycut_is_in_front_is_caught(self):
        problems = self.judge(self.declined, False, "Accessibility", (self.bundle, "SkyCutE2E"), self.handed_off)
        self.assertTrue(any("Launch Services has SkyCut" in problem for problem in problems), problems)

    def test_a_wrong_app_name_or_project_is_caught(self):
        self.assertTrue(self.judge(self.declined, False, "Accessibility", ("com.example.x", "Finder"), self.handed_off))
        wrong = dict(self.granted, frontmost_project_id="p1")
        self.assertTrue(self.judge(wrong, True, "SkyCutE2E", (self.bundle, "SkyCutE2E")))

    def test_a_missing_window_or_a_moved_editing_target_is_caught(self):
        front = (self.bundle, "SkyCutE2E")
        no_window = self.judge(self.granted, True, "SkyCutE2E", front, shown="background (no window)")
        self.assertTrue(any("own window" in problem for problem in no_window), no_window)
        moved = self.judge(self.granted, True, "SkyCutE2E", front, target="p1")
        self.assertTrue(any("editing target moved" in problem for problem in moved), moved)

    def test_a_hand_off_that_never_reached_launch_services_is_red(self):
        theirs = ("com.example.ax", "Accessibility")
        run3 = self.judge(self.declined, False, "Accessibility", theirs, focus.parse_open_log(self.run3))
        self.assertTrue(any("did not reach Launch Services" in problem for problem in run3), run3)
        for handoffs in ([(f"-b {self.bundle}", 97)], [("-b com.srtflow.SrtFlow", 0)], [("garbled", "unmatched")]):
            problems = self.judge(self.declined, False, "Accessibility", theirs, handoffs)
            self.assertTrue(any("did not reach Launch Services" in problem for problem in problems), (handoffs, problems))
        never = self.judge(self.declined, False, "Accessibility", theirs)
        self.assertTrue(any("never handed off" in problem for problem in never), never)
        twice = self.judge(self.declined, False, "Accessibility", theirs, self.handed_off * 2)
        self.assertTrue(any("2 times" in problem for problem in twice), twice)

    def test_the_wrapper_log(self):
        self.assertEqual(focus.parse_open_log("started -b a.b\n-b a.b -> 0\n"), [("-b a.b", 0)])
        self.assertEqual(focus.parse_open_log("started -b a.b\n"), [("-b a.b", None)])
        self.assertEqual(focus.parse_open_log("started -b a.b\n\nnoise\n-b a.b -> 97\n"), [("-b a.b", 97), ("noise", "unmatched")])
        self.assertEqual(focus.parse_open_log(self.run3), [(f"-b {self.bundle} -> 1", "unmatched")])
        self.assertEqual(focus.parse_open_log(""), [])

    def test_a_hand_off_that_never_finished_is_red_whatever_the_focus(self):
        """Codex CXFOCUS1R2 finding 5: an open that hung past the helper's bound leaves a start and no result."""
        hung = focus.parse_open_log(f"started -b {self.bundle}\n")
        for focused, active, app, front in ((self.granted, True, "SkyCutE2E", (self.bundle, "SkyCutE2E")),
                                            (self.declined, False, "Accessibility", ("com.example.ax", "Accessibility"))):
            problems = self.judge(focused, active, app, front, hung)
            self.assertTrue(any("never finished" in problem for problem in problems), (focused["focused"], problems))
        finished = focus.parse_open_log(f"started -b {self.bundle}\n-b {self.bundle} -> 0\n")
        self.assertEqual(self.judge(self.granted, True, "SkyCutE2E", (self.bundle, "SkyCutE2E"), finished), [])

    def test_lsappinfo_values(self):
        self.assertEqual(focus.parse_lsappinfo('"LSDisplayName"="Accessibility"'), "Accessibility")
        self.assertEqual(focus.parse_lsappinfo('"CFBundleIdentifier"="com.apple.Terminal"'), "com.apple.Terminal")
        self.assertIsNone(focus.parse_lsappinfo('"CFBundleIdentifier"=[ NULL ]'))
        self.assertIsNone(focus.parse_lsappinfo(""))

    # Codex CXFOCUS1R2 finding 1: local (act) and self-hosted Actions runners set CI and GITHUB_ACTIONS too.
    runners = (("a plain shell with the switch inherited", {"SRTFLOW_E2E_TAKE_FOCUS": "1"}, False),
               ("CI flags without RUNNER_ENVIRONMENT (act)", {"CI": "true", "GITHUB_ACTIONS": "true", "SRTFLOW_E2E_TAKE_FOCUS": "1"}, False),
               ("a self-hosted runner", {"CI": "true", "GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "self-hosted",
                                         "SRTFLOW_E2E_TAKE_FOCUS": "1"}, False),
               ("a GitHub-hosted runner", {"CI": "true", "GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted"}, True))

    def test_check_e2e_turns_the_switch_on_only_on_a_github_hosted_runner(self):
        script = (Path(__file__).resolve().parents[2] / "scripts/check-e2e.sh").read_text()
        gate = re.search(r'^if \[ "\$\{CI:-\}" = true \].*?^fi$', script, re.S | re.M)
        self.assertIsNotNone(gate, "the focus gate in check-e2e.sh")
        for name, environment, allowed in self.runners:
            result = subprocess.run(["/bin/bash", "-c", gate.group(0) + '\nprintf %s "${SRTFLOW_E2E_TAKE_FOCUS-unset}"'],
                                    env=environment, capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, "1" if allowed else "unset", name)

    def test_the_launcher_passes_it_on_only_on_a_github_hosted_runner(self):
        with tempfile.TemporaryDirectory() as root:
            for index, (name, environment, allowed) in enumerate(self.runners):
                home = Path(root) / str(index)
                home.mkdir()
                # Whatever the shell left: the launcher decides again.
                with patch.dict(launch.os.environ, dict(environment, SRTFLOW_E2E_TAKE_FOCUS="1"), clear=True):
                    env = launch.isolated_environment(home, "/bin/true")
                self.assertEqual(env.get("SRTFLOW_E2E_TAKE_FOCUS"), "1" if allowed else None, name)
                self.assertEqual(env.get("RUNNER_ENVIRONMENT"), "github-hosted" if allowed else None, name)

    def test_the_driver_runs_the_step_only_with_both(self):
        for environment, enabled in (({"SRTFLOW_E2E_TAKE_FOCUS": "1"}, False),
                                     ({"SRTFLOW_E2E_TAKE_FOCUS": "1", "RUNNER_ENVIRONMENT": "self-hosted"}, False),
                                     ({"RUNNER_ENVIRONMENT": "github-hosted"}, False),
                                     ({"SRTFLOW_E2E_TAKE_FOCUS": "1", "RUNNER_ENVIRONMENT": "github-hosted"}, True)):
            with patch.dict(focus.os.environ, environment, clear=True):
                self.assertEqual(focus.focus_enabled(), enabled, environment)

    def test_the_wrapper_opens_only_the_running_staged_app(self):
        """Run only along paths that open nothing: an id Launch Services does not list as running, another app's id."""
        on = {"SRTFLOW_E2E_TAKE_FOCUS": "1", "RUNNER_ENVIRONMENT": "github-hosted"}
        with tempfile.TemporaryDirectory() as root, patch.dict(focus.os.environ, on):
            bundle = Path(root) / "SkyCutE2E.app"
            (bundle / "Contents").mkdir(parents=True)
            staged = f"com.srtflow.e2e{os.getpid()}9.harness{time.monotonic_ns()}"
            (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": staged}))
            wrapper = Path(focus.helper_environment(bundle)["SRTFLOW_MCP_OPEN"])
            text = wrapper.read_text()
            guard, opens = text.index('/usr/bin/lsappinfo find "bundleid=$2"'), text.index(f"/usr/bin/open {shlex.quote(str(bundle))}")
            self.assertLess(guard, opens, "open runs only after Launch Services lists the staged App as running")
            self.assertEqual(text.count("/usr/bin/open"), 1, "the wrapper never opens anything but the staged App")
            self.assertTrue(wrapper.stat().st_mode & 0o111)
            for arguments, code in ((["-b", staged], 97), (["-b", "com.example.other"], 98), (["-a", "Finder"], 98)):
                self.assertEqual(subprocess.run([str(wrapper), *arguments], capture_output=True).returncode, code)
            self.assertEqual(focus.parse_open_log(focus.open_log(root).read_text()),
                             [(f"-b {staged}", 97), ("-b com.example.other", 98), ("-a Finder", 98)])
        with patch.dict(focus.os.environ, {}, clear=True):
            self.assertEqual(focus.helper_environment("/nonexistent/SkyCutE2E.app"), {})

if __name__ == "__main__":
    unittest.main()
