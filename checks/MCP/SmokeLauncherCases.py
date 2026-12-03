"""The smoke launchers' cleanup and identity, run by SmokeClientChecks.py (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md).

Every machine-level command the launchers run is a fake on PATH that logs its call: rm deletes nothing but the launcher's own
pid files and the test's holds folder, security / defaults / pkill change nothing, swift and open fail (nothing is built or
started), getconf points the identity holds at this test's folder and lsappinfo answers what the test says runs. So even a
sabotaged launcher deletes nothing in the real home and starts no app. The measurement runners run from a copy whose
smoke-env.sh only logs its calls.
"""
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
LIBRARY = ROOT / "scripts/test-app-cleanup.sh"
SKY = ("scripts/gui-smoke/sky-studio/run.sh", "SKYSTUDIO_SMOKE_DIR", "SKYSTUDIO_SMOKE_BUNDLE", "SrtFlowSkyStudioSmoke")
MEASURE = ("scripts/gui-smoke/client-measure/smoke-env.sh", "MEASURE_DIR", "MEASURE_BUNDLE", "SrtFlowMeasureSmoke")
FAKE = """#!{python}
import json, shutil, sys
from pathlib import Path
name, root, holds, log = {name!r}, Path({root!r}).resolve(), Path({holds!r}).resolve(), Path({log!r})
row = {{'cmd': name, 'args': sys.argv[1:]}}
if name == 'rm':
    row['paths'], options = [], True
    for argument in sys.argv[1:]:
        if options and argument == '--':
            options = False
            continue
        if options and argument.startswith('-'):
            continue
        path = Path(argument).resolve()
        if path.is_relative_to(holds) or '.skycut-test-session.busy' in path.parts:  # the scripts' own locks
            shutil.rmtree(path, ignore_errors=True) if path.is_dir() else path.unlink(missing_ok=True)
            continue
        action = 'blocked'
        if path.is_relative_to(root) and path.name in ('app.pid', 'server.pid'):
            path.unlink(missing_ok=True)
            action = 'removed'
        row['paths'].append([str(path), action])
elif name in ('swift', 'open'):
    with log.open('a') as output:
        output.write(json.dumps(row) + '\\n')
    sys.exit(1)
elif name == 'getconf':
    print(str(holds.parent) + '/')
elif name == 'lsappinfo':
    running = Path(str(holds.parent) + '/running')
    if running.exists() and any(argument == 'bundleID=' + line for line in running.read_text().split() for argument in sys.argv):
        print('ASN:0x0-0x1-"Fake":')
if name not in ('getconf', 'lsappinfo') and (name != 'rm' or row['paths']):  # the holds folder is this test's, not logged
    with log.open('a') as output:
        output.write(json.dumps(row) + '\\n')
"""


class SmokeLauncherChecks(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.folder = Path(self.scratch.name)
        self.holds = self.folder / "user-tmp" / "skycut-test-identities"
        self.holds.mkdir(parents=True)
        self.log = self.folder / "calls.jsonl"
        self.fakebin = self.folder / "bin"
        self.fakebin.mkdir()
        for name in ["rm", "security", "defaults", "pkill", "getconf", "lsappinfo", "swift", "open"]:
            command = self.fakebin / name
            command.write_text(FAKE.format(python=sys.executable, name=name, root=str(self.folder), holds=str(self.holds),
                                           log=str(self.log)))
            command.chmod(0o700)

    def tearDown(self):
        self.scratch.cleanup()

    def env(self, **extra):
        return {**os.environ, "PATH": str(self.fakebin) + os.pathsep + os.environ["PATH"], **extra}

    def library(self, *call):
        """Runs one function of scripts/test-app-cleanup.sh with the fakes; returns its exit status."""
        return subprocess.run(["/bin/bash", "-c", '. "$1"; shift; "$@"', "library", str(LIBRARY), *call], env=self.env(),
                              capture_output=True, text=True, timeout=30).returncode

    def session(self, name):
        folder = self.folder / name
        self.assertEqual(self.library("test_session_folder", str(folder)), 0)
        return folder

    def hold(self, identity, folder, pid):
        """Another session holds `identity`, its process (pid) still running."""
        mark = (folder / ".skycut-test-session").read_text().strip()
        self.assertEqual(self.library("test_identity_hold", identity, mark, str(folder)), 0)
        (self.holds / identity / "pid").write_text(f"{pid}\n")

    def calls(self, command=None):
        rows = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        return [row for row in rows if command is None or row["cmd"] == command]

    def launch(self, launcher, folder, identity, *arguments):
        script, folder_variable, identity_variable, _ = launcher
        return subprocess.run(["/bin/bash", str(ROOT / script), *arguments], capture_output=True, text=True, timeout=60,
                              env=self.env(**{folder_variable: str(folder), identity_variable: identity}))

    def test_stop_deletes_exactly_its_identity(self):
        # The session folder's name has "|.|": unescaped in a pkill pattern, its "." alternative matches every process.
        library = Path(os.environ["HOME"]) / "Library"
        for launcher in (SKY, MEASURE):
            with self.subTest(launcher=launcher[0]):
                self.log.unlink(missing_ok=True)
                folder = self.session(f"clean|.|up-{launcher[3]}")
                child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
                self.addCleanup(child.wait)
                self.addCleanup(child.terminate)
                pid_files = ["app.pid", "server.pid"] if launcher is SKY else ["server.pid"]
                for name in pid_files:
                    (folder / name).write_text(str(child.pid))
                identity = "com.srtflow.SrtFlow.c1.skystudiosmoke"
                result = self.launch(launcher, folder, identity, "stop")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIsNone(child.poll(), "a pid file naming another command never stops it")
                expected = {(str((folder / name).resolve()), "removed") for name in pid_files} | {
                    (str((library / part).resolve()), "blocked") for part in
                    [f"Application Support/{identity}", f"Caches/{identity}", f"HTTPStorages/{identity}",
                     f"Saved Application State/{identity}.savedState"]}
                deleted = {tuple(entry) for row in self.calls("rm") for entry in row["paths"]}
                self.assertEqual(deleted, expected, "the launcher deletes exactly its pid files and its identity's data folders")
                self.assertEqual([row["args"] for row in self.calls("security")],
                                 [["delete-generic-password", "-a", "api-key", "-s", identity + ".skystudio"]])
                self.assertEqual([row["args"] for row in self.calls("defaults")], [["delete", identity]])
                kills = [row["args"] for row in self.calls("pkill")]
                self.assertEqual(len(kills), 1, kills)
                self.assertEqual(kills[0][:2], ["-f", "--"], kills)
                self.assertTrue(re.search(kills[0][-1], f"{folder}/{launcher[3]}.app/Contents/MacOS/{launcher[3]}"))
                self.assertFalse(re.search(kills[0][-1], "/Applications/SkyCut.app/Contents/MacOS/SkyCut"), "never the user's SkyCut")
                self.assertFalse((self.holds / identity).exists(), "the stop releases the identity")

    def test_another_session_is_refused_and_keeps_the_data(self):
        # A session that holds the identity, its process running; and an app with an identity that no session holds.
        holder = self.session("holder")
        child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        self.addCleanup(child.wait)
        self.addCleanup(child.terminate)
        held, running = "com.srtflow.SrtFlow.held.skystudiosmoke", "com.srtflow.SrtFlow.byhand.skystudiosmoke"
        self.hold(held, holder, child.pid)
        (self.holds.parent / "running").write_text(running + "\n")
        for launcher in (SKY, MEASURE):
            for identity in (held, running):
                with self.subTest(launcher=launcher[0], identity=identity):
                    self.log.unlink(missing_ok=True)
                    other = self.folder / f"other-{launcher[3]}-{identity}"
                    result = self.launch(launcher, other, identity, *(["start"] if launcher is MEASURE else []))
                    self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                    self.assertEqual(self.calls(), [], "a refused start touches nothing")
                    result = self.launch(launcher, other, identity, "stop")
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    outside = [entry for row in self.calls("rm") for entry in row["paths"]
                               if not Path(entry[0]).is_relative_to(other.resolve())]
                    self.assertEqual(outside, [], "the other session's stop deletes nothing of the identity")
                    self.assertEqual(self.calls("security") + self.calls("defaults"), [])
        self.assertEqual((self.holds / held / "run").read_text().strip(), (holder / ".skycut-test-session").read_text().strip())

    def test_a_session_runs_one_command_at_a_time(self):
        for launcher in (SKY, MEASURE):
            with self.subTest(launcher=launcher[0]):
                folder = self.session(f"busy-{launcher[3]}")
                child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
                self.addCleanup(child.wait)
                self.addCleanup(child.terminate)
                busy = folder / ".skycut-test-session.busy"
                busy.mkdir()
                (busy / "pid").write_text(f"{child.pid}\n")
                result = self.launch(launcher, folder, "com.srtflow.SrtFlow.b1.skystudiosmoke", "stop")
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertEqual(self.calls(), [], "a second command of a running session touches nothing")

    def test_launchers_refuse_folders_they_did_not_make(self):
        foreign = self.folder / "foreign"
        foreign.mkdir()
        (foreign / "server.pid").write_text("1")
        for launcher in (SKY, MEASURE):
            for action in (["stop"], ["start"] if launcher is MEASURE else []):
                with self.subTest(launcher=launcher[0], action=action):
                    result = self.launch(launcher, foreign, "com.srtflow.SrtFlow.f1.skystudiosmoke", *action)
                    self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                    self.assertEqual(self.calls(), [])
                    self.assertEqual(sorted(p.name for p in foreign.iterdir()), ["server.pid"])

    def test_launchers_refuse_invalid_identities(self):
        # An identity that is not com.srtflow.<letters, digits, hyphens, dots>.skystudiosmoke, or is the release or the beta in
        # any letter case, stops the launchers and the fixture maker before any deletion, keychain or preferences call.
        owned = self.session("launcher")
        for name in ["app.pid", "server.pid"]:
            (owned / name).write_text("1")
        invalid = ["", "com.srtflow.a/b.skystudiosmoke", "com.srtflow.SrtFlow/../../x.skystudiosmoke", "../x.skystudiosmoke",
                   "com.srtflow..x.skystudiosmoke", "com.srtflow.ŞrtFlow.skystudiosmoke", "COM.SRTFLOW.SRTFLOW.BETA",
                   "com.srtflow.srtflow", "com.srtflow.SrtFlow.measure", "x.skystudiosmoke", ".skystudiosmoke"]
        fixture = self.folder / "fixture"
        for launcher in (SKY, MEASURE):
            for identity in invalid:
                with self.subTest(launcher=launcher[0], identity=identity):
                    result = self.launch(launcher, owned, identity, "stop")
                    self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                    self.assertEqual(self.calls(), [])
                    self.assertTrue(all((owned / name).exists() for name in ["app.pid", "server.pid"]))
        for identity in invalid:
            with self.subTest(fixture=identity):
                result = self.make_fixture(owned, fixture, identity)
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertFalse(fixture.exists(), "a refused fixture maker makes no folder")

    def make_fixture(self, session, fixture, identity):
        return subprocess.run(["/bin/bash", str(ROOT / "scripts/gui-smoke/client-measure/make_fixture.sh"), str(ROOT)],
                              capture_output=True, text=True, timeout=30,
                              env=self.env(MEASURE_DIR=str(session), MEASURE_FIXTURE=str(fixture), MEASURE_BUNDLE=identity))

    def test_fixture_maker_writes_only_a_new_folder_of_its_session(self):
        identity = "com.srtflow.SrtFlow.m1.skystudiosmoke"
        session = self.session("measure")
        fixture = self.folder / "fixture"
        result = self.make_fixture(session, fixture, identity)
        self.assertEqual(result.returncode, 2, "the session in MEASURE_DIR does not hold the identity: " + result.stderr)
        self.assertFalse(fixture.exists())
        child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        self.addCleanup(child.wait)
        self.addCleanup(child.terminate)
        self.hold(identity, session, child.pid)
        existing = self.folder / "existing"
        existing.mkdir()
        (existing / "shot-a.mp4").write_text("the user's file")
        for target in (existing, self.folder / "not-yet" / ".." / "existing"):
            with self.subTest(target=str(target)):
                result = self.make_fixture(session, target, identity)
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertEqual(sorted(p.name for p in existing.iterdir()), ["shot-a.mp4"])
                self.assertEqual((existing / "shot-a.mp4").read_text(), "the user's file")
        self.assertFalse((self.folder / "not-yet").exists(), "a refused path with a \"..\" made a folder on its way")
        self.assertEqual(self.calls(), [])

    def test_a_dot_path_makes_nothing(self):
        # A folder path with a "." or ".." part is refused before anything is made: no folder on its way, none inside a folder
        # that exists (scripts/test-app-cleanup.sh, test_folder_path_ok).
        existing = self.folder / "existing"
        existing.mkdir()
        before = sorted(p.name for p in self.folder.iterdir())
        for rule in ("test_claim_folder", "test_session_folder"):
            for path in (f"{self.folder}/not-yet/..", f"{self.folder}/not-yet/../made", f"{existing}/not-yet/..",
                         f"{existing}/sub/.", f"{self.folder}/./made"):
                with self.subTest(rule=rule, path=path):
                    self.assertEqual(self.library(rule, path), 2)
                    self.assertEqual(sorted(p.name for p in self.folder.iterdir()), before)
                    self.assertEqual(list(existing.iterdir()), [])

    def test_a_refused_runner_stops_no_session(self):
        # A measurement runner refused before its own start (a --label that is no plain name, or names a folder these scripts
        # did not make) never runs smoke-env.sh: its stop would end the session another runner is driving, and makes nothing.
        tree = self.folder / "tree"
        for part in ("scripts/test-app-cleanup.sh", "scripts/test-defaults-cleanup.sh", "scripts/gui-smoke/mcpclient.py",
                     "scripts/gui-smoke/client-measure/run_claude.py", "scripts/gui-smoke/client-measure/run_codex.py",
                     "scripts/gui-smoke/client-measure/tasks.json"):
            (tree / part).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / part, tree / part)
        calls = self.folder / "smoke-env-calls"
        fake = tree / "scripts/gui-smoke/client-measure/smoke-env.sh"
        fake.write_text(f'#!/bin/bash\necho "$1" >> {shlex.quote(str(calls))}\n')
        fake.chmod(0o700)
        runs, master = self.folder / "runs", self.folder / "master"
        (runs / "taken").mkdir(parents=True)
        master.mkdir()
        (master / ".fixture-complete").write_text("")
        for runner in ("run_claude.py", "run_codex.py"):
            for label in ("taken", ".", "..", "../outside", "a/b"):
                with self.subTest(runner=runner, label=label):
                    calls.unlink(missing_ok=True)
                    result = subprocess.run([sys.executable, str(fake.parent / runner), "tasks", "--label", label],
                                            capture_output=True, text=True, timeout=60,
                                            env=self.env(MEASURE_DIR=str(self.folder / "session"),
                                                         MEASURE_FIXTURE=str(master), MEASURE_RUNS=str(runs)))
                    self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertFalse(calls.exists(), "a refused runner ran smoke-env.sh (its stop ends the live session)")
                    self.assertEqual(sorted(p.name for p in runs.iterdir()), ["taken"])
                    self.assertFalse((self.folder / "outside").exists())

    def test_drivers_talk_only_to_the_session_app(self):
        # A Sky Studio driver's helper gets no inherited SRTFLOW_MCP_* (which would point it at another app), and starts only
        # once the session's app names the session's own smoke identity: with no id, or the release's, the helper would take
        # the release's socket, the user's running SkyCut. Run as a driver would, on a fake home and a marked session.
        session = self.session("drivers")
        plist = session / "SrtFlowSkyStudioSmoke.app/Contents/Info.plist"
        plist.parent.mkdir(parents=True)
        home = self.folder / "home"
        home.mkdir()
        probe = ("import json, sys; sys.path.insert(0, sys.argv[1]); import smoke_session; smoke_session.folder(); "
                 "print(json.dumps(smoke_session.mcp_env()))")

        def driver(named, identity):
            plist.write_bytes(plistlib.dumps({} if named is None else {"CFBundleIdentifier": named}))
            env = self.env(HOME=str(home), SKYSTUDIO_SMOKE_DIR=str(session), SKYSTUDIO_SMOKE_BUNDLE=identity,
                           SRTFLOW_MCP_SOCKET="/nonexistent/x.sock", SRTFLOW_MCP_APP="/Applications/SkyCut.app",
                           SRTFLOW_MCP_PROVIDERS="/nonexistent/providers")
            return subprocess.run([sys.executable, "-c", probe, str(ROOT / "scripts/gui-smoke/sky-studio")],
                                  capture_output=True, text=True, timeout=30, env=env)

        mine, other = "com.srtflow.SrtFlow.d1.skystudiosmoke", "com.srtflow.SrtFlow.d2.skystudiosmoke"
        wrong_app, wrong_id = "not this session's identity", "is not a smoke identity run.sh takes"
        for named, identity, says in [(None, mine, wrong_app), ("com.srtflow.SrtFlow", mine, wrong_app),
                                      ("com.srtflow.SrtFlow.beta", mine, wrong_app), (other, mine, wrong_app),
                                      ("com.srtflow.SrtFlow", "com.srtflow.SrtFlow", wrong_id)]:
            with self.subTest(plist=named, identity=identity):
                result = driver(named, identity)
                self.assertEqual(result.returncode, 1)
                self.assertTrue(result.stdout == "", "a refused driver made its helper's environment")  # never print it
                self.assertIn(says, result.stderr)
        result = driver(mine, mine)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({key: value for key, value in json.loads(result.stdout).items() if key.startswith("SRTFLOW_MCP_")},
                         {"SRTFLOW_MCP_NO_LAUNCH": "1"})
