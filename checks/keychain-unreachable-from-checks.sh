#!/bin/bash
# Scan guard (Codex on PR #604, the guard finding and round 2 finding 7): no check can reach the user's real keychain, even when
# it fails.
#  1. Every swiftc command in scripts/ is read for its real compile list (literal paths, `dir/*.swift`, `$HERE`-style script
#     directories, the App's object list); a source it cannot resolve fails here. A binary that contains the keychain boundary
#     (KeychainNative / KeychainSecret, or the whole App) must have, as the first executable statement of its entry (main.swift's
#     first statement after imports, or an @main type's main()), KeychainNative.lockForChecks(): from then on the process cannot
#     select the real keychain at all (KeychainNative.layer answers the lock whatever is passed). The one exception is
#     scripts/check-keychain.sh, run by hand against its own dedicated item: it must never lock.
#  2. Every Swift entry under checks/ and scripts/ is built by a script read here (a hand-run one-off is named below, and must not
#     touch the keychain code).
#  3. Check sources never call SecItem* / SecKeychain* themselves, and never build a KeychainSecret without their own stand-in
#     (`native:`, not nil; the one lock proof in checks/SkyStudio/ConnectKeychainChecks.swift excepted), checks/Keychain/ (the
#     manual check) excepted.
#  4. Only Sources/SrtFlow/KeychainNative.swift calls the native keychain (checks/sky-studio-wiring.sh pins the same in Sources).
# check-e2e's App is a separate process (not an in-process check): under its scratch bundle id it does one silent launch query of
# its own scratch service (no dialog, never the installed SkyCut's service); docs/architecture/sky-studio-account.md says so.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import glob, re, shlex, sys
from pathlib import Path

problems = []
MANUAL = "scripts/check-keychain.sh"
# A binary that links the whole App (spelled in two parts: this scan guard itself links nothing, checks/check-all-shards.sh).
LINKS_APP = "Objects." + "LinkFileList"
BOUNDARY = {"Sources/SrtFlow/KeychainNative.swift", "Sources/SrtFlow/KeychainSecret.swift"}
LOCK = "KeychainNative.lockForChecks()"
# Entries no script builds: hand-run one-offs, allowed only while they reach no keychain code.
HAND_RUN = {"checks/SubtitleGenSpike/main.swift"}
LOCK_PROOF = "checks/SkyStudio/ConnectKeychainChecks.swift"
# swiftc options whose next word is their value (a path, a name), never a source.
FLAGS_WITH_VALUE = {"-o", "-target", "-I", "-L", "-F", "-module-name", "-module-cache-path", "-sdk", "-Xlinker", "-Xcc",
                    "-Xfrontend", "-framework", "-emit-module-path", "-swift-version", "-D", "-j", "-num-threads", "-l",
                    "-emit-executable", "-output-file-map", "-vfsoverlay"}

def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return "\n".join(line.split("//", 1)[0] for line in text.splitlines())

def is_entry(path):
    return path.endswith("/main.swift") or re.search(r"^\s*@main\b", Path(path).read_text(), re.M) is not None

def first_statement(path):
    """The entry's first executable statement: in main.swift the first line after imports, in an @main type main()'s first."""
    code = strip_comments(Path(path).read_text())
    if not path.endswith("/main.swift"):
        found = re.search(r"static\s+func\s+main\s*\(\s*\)[^{]*\{", code)
        if not found:
            return None
        code = code[found.end():]
    for line in code.splitlines():
        line = line.strip()
        if not line or re.match(r"(@testable\s+)?import\s", line):
            continue
        return line
    return None

def directories(script, text):
    """`NAME="$(cd "$(dirname "$0")" && pwd)"`-style assignments: the script's own directory."""
    here = str(Path(script).parent)
    names = re.findall(r'^\s*([A-Za-z_][A-Za-z0-9_]*)="?\$\((?:cd "\$\(dirname "\$0"\)" && pwd|dirname "\$0")\)"?\s*$', text, re.M)
    return {name: here for name in names}

built = set()
checked = 0
scripts = sorted(set(glob.glob("scripts/**/*.sh", recursive=True)))
for script in scripts:
    text = Path(script).read_text()
    dirs = directories(script, text)
    for line in re.sub(r"\\\n", " ", text).splitlines():
        if not re.search(r"(^|[\s;&|(])(xcrun\s+)?swiftc\s", line) or line.lstrip().startswith("#"):
            continue
        try:
            tokens = shlex.split(line, comments=True)
        except ValueError:
            problems.append(f"{script}: a swiftc command this guard cannot read: {line.strip()[:120]}")
            continue
        sources, links_app, unresolved = [], False, []
        previous = ""
        for token in tokens:
            flag_value, previous = previous in FLAGS_WITH_VALUE, token
            if token.startswith("@"):
                if LINKS_APP in token:
                    links_app = True
                else:
                    unresolved.append(token)
                continue
            if flag_value or token.startswith("-"):
                continue
            if re.fullmatch(r"\$\{?BUILD_DIR\}?/(SrtFlowCore|SrtFlowMCPKit|SrtFlowWebMotionKit|SrtFlowKokoro|SrtFlowShared)\.build/\*\.o", token):
                continue   # a library target's objects: no keychain code in them (KeychainNative is the App's)
            if re.match(r"\$\{?BUILD_DIR\}?/SrtFlow\.(build|product)/", token):
                links_app = True   # the App's own objects
                continue
            for name, value in dirs.items():
                token = token.replace("${" + name + "}", value).replace("$" + name, value)
            if "$" in token or "`" in token:
                unresolved.append(token)   # a source list moved into a variable: what it adds can't be read here
            elif not (token.endswith(".swift") or "*.swift" in token):
                continue
            elif "*" in token:
                sources += sorted(glob.glob(token))
            else:
                sources.append(token)
        if unresolved:
            problems.append(f"{script}: a compile list this guard cannot resolve ({', '.join(unresolved)}): list the sources literally")
            continue
        missing = [s for s in sources if not Path(s).is_file()]
        if missing:
            problems.append(f"{script}: compiles files that are not there: {missing}")
            continue
        entries = [s for s in sources if is_entry(s)]
        built.update(entries)
        reaches = links_app or any(s in BOUNDARY for s in sources)
        if script == MANUAL:
            for entry in entries:
                if LOCK in Path(entry).read_text():
                    problems.append(f"{entry}: the manual check uses the real keychain on purpose (its dedicated item): it never locks")
            continue
        if not reaches:
            continue
        if not entries:
            problems.append(f"{script}: a binary that contains the keychain code, but no entry found to check")
        for entry in entries:
            checked += 1
            first = first_statement(entry)
            if first is None or not first.startswith(LOCK):
                problems.append(f"{entry} ({script}): its first executable statement must be {LOCK} (found: {first!r})")

for path in sorted(glob.glob("checks/**/*.swift", recursive=True) + glob.glob("scripts/**/*.swift", recursive=True)):
    if not is_entry(path) or path in built:
        continue
    if path in HAND_RUN:
        if re.search(r"Keychain(Secret|Native)|SkyStudioKey|SecItem|SecKeychain", Path(path).read_text()):
            problems.append(f"{path}: a hand-run one-off must not reach the keychain code")
        continue
    problems.append(f"{path}: an entry no script here builds: its compile list can't be resolved (build it from a script in scripts/)")

for path in sorted(glob.glob("checks/**/*.swift", recursive=True)):
    if path.startswith("checks/Keychain/"):
        continue
    code = strip_comments(Path(path).read_text())
    if re.search(r"\bSec(Item|Keychain)[A-Za-z]+\(", code):
        problems.append(f"{path}: a check calls the native keychain itself")
    for match in re.finditer(r"\bKeychainSecret\(", code):
        call = code[match.start():code.find(")", match.start()) + 1]
        if "native:" not in call:
            problems.append(f"{path}: a KeychainSecret without its own stand-in (native:): {call[:90]}")
        elif re.search(r"native:\s*nil\b", call) and path != LOCK_PROOF:
            problems.append(f"{path}: native: nil is the process's own keychain (the lock in a check): only the lock proof does that")
    if re.search(r"KeychainNative\.system\b", code):
        problems.append(f"{path}: a check names the real keychain (KeychainNative.system is private to its file)")

natives = [p for p in glob.glob("Sources/**/*.swift", recursive=True)
           if re.search(r"\bSec(Item(Add|Update|Delete|CopyMatching)|Keychain(Set|Get)UserInteractionAllowed)\(",
                        strip_comments(Path(p).read_text()))]
if natives != ["Sources/SrtFlow/KeychainNative.swift"]:
    problems.append(f"only Sources/SrtFlow/KeychainNative.swift calls the native keychain: {natives}")

if problems:
    for problem in problems:
        print("✗ " + problem, file=sys.stderr)
    sys.exit(1)
print(f"✓ keychain-unreachable-from-checks: {checked} check / render entries lock the keychain as their first statement; every "
      "compile list resolved and every entry built by a script; no check calls the keychain or builds a KeychainSecret without a "
      "stand-in; only KeychainNative calls the native keychain")
PY
