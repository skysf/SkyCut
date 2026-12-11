#!/bin/bash
# Scan guard (Codex on PR #604, the guard finding, 2026-12-12): no check can reach the user's real keychain, even when it fails.
#  1. Every in-process check or render binary whose swiftc command compiles KeychainSecret or links the App calls
#     KeychainNative.lockForChecks() in its main before its first await: from then on the whole process refuses the real
#     keychain (reads find nothing, writes and deletes fail), so a forgotten injection or a regressed guard under test writes
#     nothing. The one exception is scripts/check-keychain.sh, run by hand against its own dedicated item.
#  2. Check sources never call SecItem* / SecKeychain* themselves, and never build a KeychainSecret without their own stand-in
#     (`native:`), checks/Keychain/ (that manual check) excepted.
#  3. Only Sources/SrtFlow/KeychainNative.swift calls the native keychain (checks/sky-studio-wiring.sh pins the same in Sources).
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import glob, re, sys
from pathlib import Path

problems = []
MANUAL = "scripts/check-keychain.sh"
# A binary that links the whole App (spelled in two parts: this scan guard itself links nothing, checks/check-all-shards.sh).
LINKS_APP = "Objects." + "LinkFileList"

def commands(text):
    """The script's logical lines (backslash continuations joined)."""
    return re.sub(r"\\\n", " ", text).splitlines()

checked = 0
for script in sorted(glob.glob("scripts/check-*.sh") + glob.glob("scripts/render-*.sh")):
    if script == MANUAL:
        continue
    for line in commands(Path(script).read_text()):
        if "swiftc" not in line or line.lstrip().startswith("#"):
            continue
        if "Sources/SrtFlow/KeychainSecret.swift" not in line and LINKS_APP not in line:
            continue
        files = set(re.findall(r"checks/[A-Za-z0-9_./-]+\.swift", line))
        for directory in re.findall(r"(checks/[A-Za-z0-9_/-]+)/\*\.swift", line):
            files |= set(glob.glob(directory + "/*.swift"))
        mains = [f for f in sorted(files) if Path(f).is_file()
                 and ("@main" in Path(f).read_text() or f.endswith("/main.swift"))]
        if not mains:
            problems.append(f"{script}: a binary that can reach the keychain code, but no main file found to check")
        for main in mains:
            checked += 1
            source = Path(main).read_text()
            lock = source.find("KeychainNative.lockForChecks()")
            start = source.find("func main(")
            first_await = source.find("await ", start if start != -1 else 0)
            if lock == -1:
                problems.append(f"{main} ({script}): main never calls KeychainNative.lockForChecks(): this check could reach the real keychain")
            elif first_await != -1 and lock > first_await:
                problems.append(f"{main} ({script}): KeychainNative.lockForChecks() comes after the first await: lock first")

for path in sorted(glob.glob("checks/**/*.swift", recursive=True)):
    if path.startswith("checks/Keychain/"):
        continue
    source = Path(path).read_text()
    code = "\n".join(line.split("//", 1)[0] for line in source.splitlines())
    if re.search(r"\bSec(Item|Keychain)[A-Za-z]+\(", code):
        problems.append(f"{path}: a check calls the native keychain itself")
    for match in re.finditer(r"\bKeychainSecret\(", code):
        call = code[match.start():code.find(")", match.start()) + 1]
        if "native:" not in call:
            problems.append(f"{path}: a KeychainSecret without its own stand-in (native:): {call[:90]}")

natives = [p for p in glob.glob("Sources/**/*.swift", recursive=True)
           if re.search(r"\bSec(Item(Add|Update|Delete|CopyMatching)|Keychain(Set|Get)UserInteractionAllowed)\(",
                        "\n".join(l.split("//", 1)[0] for l in Path(p).read_text().splitlines()))]
if natives != ["Sources/SrtFlow/KeychainNative.swift"]:
    problems.append(f"only Sources/SrtFlow/KeychainNative.swift calls the native keychain: {natives}")
if "lockForChecks" in Path(MANUAL).read_text():
    problems.append(f"{MANUAL}: the manual check is the one that uses the real keychain on purpose (dedicated item)")

if problems:
    for problem in problems:
        print("✗ " + problem, file=sys.stderr)
    sys.exit(1)
print(f"✓ keychain-unreachable-from-checks: {checked} check / render mains lock the keychain first; no check calls it or builds "
      "a KeychainSecret without a stand-in; only KeychainNative calls the native keychain")
PY
