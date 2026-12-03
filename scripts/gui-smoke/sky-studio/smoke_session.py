"""The Sky Studio smoke's session folder for the drivers here: SKYSTUDIO_SMOKE_DIR, taken only when run.sh made it (it carries
the mark of scripts/test-app-cleanup.sh's test_session_folder). A driver writes its reports and work files only there, so
pointed at any other folder it stops before it writes anything (rule 1 of scripts/test-app-cleanup.sh)."""
import os
from pathlib import Path
import subprocess
import sys

LIBRARY = Path(__file__).resolve().parents[2] / "test-app-cleanup.sh"


def folder(default="/private/tmp/srtflow-skystudio-smoke"):
    path = Path(os.environ.get("SKYSTUDIO_SMOKE_DIR", default))
    made = subprocess.run(["/bin/bash", "-c", '. "$1" && test_folder_made "$2"', "smoke_session", str(LIBRARY), str(path)])
    if made.returncode != 0:
        sys.exit(f"{path} is not a session folder scripts/gui-smoke/sky-studio/run.sh made: start the session with run.sh first")
    return path
