"""The Sky Studio smoke's session for the drivers here. Its folder: SKYSTUDIO_SMOKE_DIR, taken only when run.sh made it (it
carries the mark of scripts/test-app-cleanup.sh's test_session_folder). A driver writes its reports and work files only there,
so pointed at any other folder it stops before it writes anything (rule 1 of scripts/test-app-cleanup.sh). Its app: every
driver's helper runs with mcp_env(), so it talks only to the session's test app, and bundle() is that app's identity."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys

LIBRARY = Path(__file__).resolve().parents[2] / "test-app-cleanup.sh"
TAKEN = None  # the session folder this driver took (folder()): mcp_env() checks the app in it


def folder(default="/private/tmp/srtflow-skystudio-smoke"):
    global TAKEN
    path = Path(os.environ.get("SKYSTUDIO_SMOKE_DIR", default))
    made = subprocess.run(["/bin/bash", "-c", '. "$1" && test_folder_made "$2"', "smoke_session", str(LIBRARY), str(path)])
    if made.returncode != 0:
        sys.exit(f"{path} is not a session folder scripts/gui-smoke/sky-studio/run.sh made: start the session with run.sh first")
    TAKEN = path
    return path


def mcp_env():
    """The skycut-mcp helper's environment, with every inherited SRTFLOW_MCP_* dropped: the helper then connects to the app it
    sits in, the session's test app, never to an app, socket or providers file a terminal names (the user's SkyCut included).
    It takes that app's socket from the app's plist, the release's when the plist names no id or the release's (a start that
    stopped before setting the session's id leaves packaging's): so the driver stops first, before any helper starts, unless
    the session's app names the session's identity."""
    identity = bundle()
    if TAKEN is None:
        sys.exit("No session folder taken (smoke_session.folder()): no helper was started")
    plist = TAKEN / "SrtFlowSkyStudioSmoke.app/Contents/Info.plist"
    try:
        with plist.open("rb") as file:
            named = plistlib.load(file).get("CFBundleIdentifier")
    except Exception:  # missing, unreadable or not a plist: it names no identity
        named = None
    if named != identity:
        sys.exit(f"{plist} names {named!r}, not this session's identity {identity!r}: start the session again with run.sh "
                 "(no helper was started)")
    env = {key: value for key, value in os.environ.items() if not key.startswith("SRTFLOW_MCP_")}
    env["SRTFLOW_MCP_NO_LAUNCH"] = "1"
    return env


def bundle():
    """The session's identity, as run.sh takes it: SKYSTUDIO_SMOKE_BUNDLE, or its default when unset. One that run.sh refuses
    (test_smoke_identity_ok: com.srtflow.<letters, digits, hyphens, dots>.skystudiosmoke, never the release or the beta)
    stops the driver."""
    identity = os.environ.get("SKYSTUDIO_SMOKE_BUNDLE", "com.srtflow.SrtFlow.skystudiosmoke")
    ok = subprocess.run(["/bin/bash", "-c", '. "$1" && test_smoke_identity_ok "$2"', "smoke_session", str(LIBRARY), identity])
    if ok.returncode != 0:
        sys.exit(f"SKYSTUDIO_SMOKE_BUNDLE {identity!r} is not a smoke identity run.sh takes: com.srtflow.<letters, digits, "
                 "hyphens, dots>.skystudiosmoke, never the release or the beta")
    return identity
