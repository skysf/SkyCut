"""真起假的 MCP 小程序，验证冒烟客户端不会把断线 / 协议错误当成功；不连 App、不碰网络。"""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/gui-smoke"))
from mcpclient import MCP


class SmokeClientChecks(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.clients = []

    def tearDown(self):
        for client in self.clients:
            client.close()
            client.p.wait(timeout=3)
        self.scratch.cleanup()

    def client(self, mode):
        helper = Path(self.scratch.name) / mode
        helper.write_text(f"#!{sys.executable}\n" + """
import json, sys, time
for line in sys.stdin:
    request = json.loads(line)
    if 'id' not in request: continue
    rid = request['id']
    if request['method'] == 'initialize':
        answer = {'result': {}}
    elif MODE == 'exit':
        sys.exit(7)
    elif MODE == 'malformed':
        print('not JSON', flush=True)
        continue
    elif MODE == 'silent':
        time.sleep(5)
        continue
    elif MODE in ['id_list', 'id_object', 'id_boolean']:
        rid = {'id_list': [], 'id_object': {}, 'id_boolean': True}[MODE]
        answer = {'result': {}}
    elif MODE == 'rpc_error':
        answer = {'error': {'code': -32603, 'message': 'fixture failure'}}
    else:
        answer = {'result': {'content': [{'type': 'text', 'text': '{"status":"ok"}'}]}}
    print(json.dumps({'jsonrpc': '2.0', 'id': rid, **answer}), flush=True)
""".replace("MODE", repr(mode)))
        helper.chmod(0o700)
        client = MCP(str(helper))
        self.clients.append(client)
        return client

    def test_success(self):
        self.assertEqual(self.client("success").call("get_status", timeout=1), ({"status": "ok"}, False))

    def test_json_rpc_error_is_failure(self):
        with self.assertRaisesRegex(RuntimeError, "fixture failure"):
            self.client("rpc_error").call("generate_media", timeout=0.5)

    def test_eof_wakes_waiter(self):
        with self.assertRaisesRegex(RuntimeError, "closed|exited"):
            self.client("exit").call("generate_media", timeout=0.5)

    def test_malformed_response_is_failure(self):
        with self.assertRaisesRegex(RuntimeError, "JSON|protocol"):
            self.client("malformed").call("get_status", timeout=0.5)

    def test_invalid_response_id_wakes_waiter(self):
        for mode in ['id_list', 'id_object', 'id_boolean']:
            with self.subTest(mode=mode):
                client = self.client(mode)
                with self.assertRaisesRegex(RuntimeError, "JSON|protocol"):
                    client.call("get_status", timeout=0.2)
                self.assertEqual(client.waiting, {})

    def test_timeout_names_call_and_removes_waiter(self):
        client = self.client("silent")
        with self.assertRaisesRegex(TimeoutError, "generate_media"):
            client.call("generate_media", timeout=0.1)
        self.assertEqual(client.waiting, {})

    def test_logged_runner_preserves_failure(self):
        log = Path(self.scratch.name) / "run.log"
        runner = ROOT / "scripts/gui-smoke/run-logged.sh"
        result = subprocess.run(["/bin/bash", str(runner), str(log), sys.executable, "-c",
                                 "print('fixture failed'); raise SystemExit(7)"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)
        self.assertIn("fixture failed", log.read_text())

    def fake_commands(self, owned):
        """A PATH folder whose rm, security, defaults and pkill only log their calls. rm removes nothing but the launcher's own
        pid files in `owned`, inside this test's folder: never anything in the real home, even while a launcher is sabotaged."""
        folder = Path(self.scratch.name)
        fakebin = folder / "bin"
        fakebin.mkdir(exist_ok=True)
        log = folder / "calls.jsonl"
        for name in ["rm", "security", "defaults", "pkill"]:
            command = fakebin / name
            command.write_text(f"#!{sys.executable}\n" + f"""
import json, sys
from pathlib import Path
root, owned, log, name = Path({str(folder)!r}), Path({str(owned)!r}), Path({str(log)!r}), {name!r}
row = {{'cmd': name, 'args': sys.argv[1:]}}
if name == 'rm':
    row['paths'] = []
    for argument in sys.argv[1:]:
        if argument.startswith('-'): continue
        path = Path(argument).resolve()
        action = 'blocked'
        if path.is_relative_to(root.resolve()) and path.parent == owned.resolve() and path.name in ('app.pid', 'server.pid'):
            path.unlink(missing_ok=True)
            action = 'removed'
        row['paths'].append([str(path), action])
with log.open('a') as output:
    output.write(json.dumps(row) + '\\n')
""")
            command.chmod(0o700)
        return fakebin, log

    def test_cleanup_deletes_exactly_its_identity(self):
        # A real unrelated process and socket stay; every machine-level call is intercepted, and the launcher deletes exactly
        # its own pid files and its identity's three data folders, through scripts/test-app-cleanup.sh.
        folder = Path(self.scratch.name)
        cleanup = folder / "cleanup"
        cleanup.mkdir()
        fakebin, log = self.fake_commands(cleanup)
        protected = folder / "mcp.sock"
        sentinel = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(sentinel.close)
        sentinel.bind(str(protected))
        child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        identity = "com.srtflow.SrtFlow.skystudiosmoke"
        try:
            for name in ["app.pid", "server.pid"]:
                (cleanup / name).write_text(str(child.pid))
            result = subprocess.run(["/bin/bash", str(ROOT / "scripts/gui-smoke/sky-studio/run.sh"), "stop"],
                                    env={**os.environ, "SKYSTUDIO_SMOKE_DIR": str(cleanup), "SKYSTUDIO_SMOKE_BUNDLE": identity,
                                         "PATH": str(fakebin) + os.pathsep + os.environ["PATH"]},
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIsNone(child.poll(), "stale test PID must not terminate another command")
            rows = [json.loads(line) for line in log.read_text().splitlines()]
            library = Path(os.environ["HOME"]) / "Library"
            expected = {(str((cleanup / name).resolve()), "removed") for name in ["app.pid", "server.pid"]} | {
                (str((library / "Application Support" / identity).resolve()), "blocked"),
                (str((library / "Caches" / identity).resolve()), "blocked"),
                (str((library / "Saved Application State" / f"{identity}.savedState").resolve()), "blocked")}
            deleted = {tuple(entry) for row in rows if row["cmd"] == "rm" for entry in row["paths"]}
            self.assertEqual(deleted, expected, "the launcher deletes exactly its pid files and its identity's data folders")
            self.assertEqual([row["args"] for row in rows if row["cmd"] == "security"],
                             [["delete-generic-password", "-a", "api-key", "-s", identity + ".skystudio"]])
            self.assertEqual([row["args"] for row in rows if row["cmd"] == "defaults"], [["delete", identity]])
            kills = [row["args"] for row in rows if row["cmd"] == "pkill"]
            executable = f"{cleanup}/SrtFlowSkyStudioSmoke.app/Contents/MacOS/SrtFlowSkyStudioSmoke"
            self.assertEqual(len(kills), 1, kills)
            self.assertTrue(re.search(kills[0][-1], executable), "the stop matches its own app")
            self.assertFalse(re.search(kills[0][-1], "/Applications/SkyCut.app/Contents/MacOS/SkyCut"), "never the user's SkyCut")
            subprocess.run([str(fakebin / "rm"), "-f", str(protected)], check=True, timeout=5)
            self.assertTrue(protected.is_socket(), "cleanup must preserve another live socket outside its owned directory")
        finally:
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=3)

    def test_launchers_refuse_invalid_identities(self):
        # An identity that is not com.srtflow.<letters, digits, hyphens, dots>.skystudiosmoke, or is the release or the beta in
        # any letter case, stops both launchers before any deletion, keychain or preferences call.
        folder = Path(self.scratch.name)
        owned = folder / "launcher"
        owned.mkdir()
        fakebin, log = self.fake_commands(owned)
        for name in ["app.pid", "server.pid"]:
            (owned / name).write_text("1")
        invalid = ["", "com.srtflow.a/b.skystudiosmoke", "com.srtflow.SrtFlow/../../x.skystudiosmoke", "../x.skystudiosmoke",
                   "com.srtflow..x.skystudiosmoke", "com.srtflow.\u015ertFlow.skystudiosmoke", "COM.SRTFLOW.SRTFLOW.BETA",
                   "com.srtflow.srtflow", "com.srtflow.SrtFlow.measure", "x.skystudiosmoke", ".skystudiosmoke"]
        launchers = {"scripts/gui-smoke/sky-studio/run.sh": "SKYSTUDIO_SMOKE_BUNDLE",
                     "scripts/gui-smoke/client-measure/smoke-env.sh": "MEASURE_BUNDLE"}
        for script, variable in launchers.items():
            for identity in invalid:
                env = {**os.environ, variable: identity, "SKYSTUDIO_SMOKE_DIR": str(owned), "MEASURE_DIR": str(owned),
                       "PATH": str(fakebin) + os.pathsep + os.environ["PATH"]}
                result = subprocess.run(["/bin/bash", str(ROOT / script), "stop"], env=env, capture_output=True, text=True,
                                        timeout=10)
                self.assertEqual(result.returncode, 2, f"{script} with {identity!r}: {result.stdout}{result.stderr}")
                calls = log.read_text() if log.exists() else ""
                self.assertEqual(calls, "", f"{script} with {identity!r} made calls: {calls}")
                self.assertTrue(all((owned / name).exists() for name in ["app.pid", "server.pid"]),
                                f"{script} with {identity!r} deleted its pid files")

if __name__ == "__main__":
    unittest.main()
