"""Part of checks/test-app-cleanup.sh: print every line in scripts/ and checks/ (shell or Python) that deletes a path under
~/Library/Application Support, Caches or Saved Application State outside scripts/test-app-cleanup.sh, whose
remove_test_app_folders is the only code allowed to (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md).

A line counts when it deletes (rm, rmdir, unlink, find -delete, shutil.rmtree, os.remove / unlink / rmdir, Path.unlink /
rmdir) and names such a folder, either literally or through a name this file assigned one (SUPPORT="$HOME/Library/...").
Run from the repository root; prints nothing when the rule holds.
"""
import pathlib
import re
import subprocess

ALLOWED = {"scripts/test-app-cleanup.sh", "checks/test-app-cleanup.sh", "checks/test-app-cleanup/deletions.py"}
LIBRARY = re.compile(r'Library/(Application Support|Caches|Saved Application State)'
                     r'|["\'](Application Support|Caches|Saved Application State)["\']')
DELETING = re.compile(r'(^|[;&|(`\s])(rm|rmdir|unlink)\s|\s-delete(\s|$)|rmtree|os\.(remove|unlink|rmdir)\(|\.(unlink|rmdir)\(')
ASSIGNMENT = re.compile(r'^\s*(?:local\s+|export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=')


def offenders(name, text):
    lines = text.splitlines()
    held = {match.group(1) for line in lines if LIBRARY.search(line) for match in [ASSIGNMENT.match(line)] if match}
    for number, line in enumerate(lines, 1):
        code = line.split("#", 1)[0] if name.endswith(".sh") else line
        if not DELETING.search(code):
            continue
        if LIBRARY.search(code) or any(re.search(r'(\$\{?|\b)' + re.escape(held_name) + r'\b', code) for held_name in held):
            yield f"{name}:{number}: {line.strip()}"


def main():
    files = subprocess.run(["git", "ls-files", "scripts", "checks"], capture_output=True, text=True, check=True).stdout.split("\n")
    for name in files:
        if name.endswith((".sh", ".py")) and name not in ALLOWED:
            for line in offenders(name, pathlib.Path(name).read_text(errors="replace")):
                print(line)


if __name__ == "__main__":
    main()
