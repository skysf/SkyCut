#!/usr/bin/env python3
"""The SwiftPM half of checks/native-local-checks.sh: every SwiftPM call in scripts/, checks/ and .github/workflows/
uses the native build system (scripts/swiftpm.sh; docs/build/build-and-packaging.md "SwiftPM's build system").

Why: Xcode 27.2's SwiftPM builds with swiftbuild by default, into another .build layout. The checks compile and link
against the native one, and a bare build leaves the native folder's products there, stale
(docs/bugfixes/2026-12-10-swiftpm-default-build-system.md).

A SwiftPM call, in shell code (scripts, the run: blocks of workflows, and strings run by bash -c, sh -c or eval), is:
- the driver by name or by a path ending in /swift ("${TOOLCHAIN}/usr/bin/swift" too), wherever a word starts (xcrun,
  env, command, run_check "…" before it), followed by build, run, test or package, continuation lines joined;
- the driver followed by a quoted or variable subcommand ("$SUB", "$@"): it can't be told apart;
- a variable named for swift followed by a literal subcommand ("$SWIFT" build; such a variable followed by anything
  else is as often a Swift source file passed as an argument);
- the separate tools swift-build, swift-run, swift-test and swift-package.
Each carries exactly one --build-system, native, in its own command (not in a later one; SwiftPM takes the last).
scripts/swiftpm.sh's `swiftpm` adds the flag itself: it never gets --build-system, and its file sources
scripts/swiftpm.sh before the first call. Fix round 1 (2026-12-10) added two rules: a call carries at most one --target
and at most one --product (SwiftPM builds only the last), and a script asks for the bin path (--show-bin-path) only
after a build earlier in the same script, so it never takes products an earlier run left there. Text in quotes is a message or a pattern (`echo "==> swift build …"`,
`grep 'swift build'`) unless it runs inside $( … ) or backticks; comments don't count.
Python, Swift and heredoc bodies go line by line: "swift build …" in a string, ["swift", "build", …] and the
swift-build tools need --build-system native on the same line; a path ending in /swift needs it in the same file.

Usage: swiftpm-calls.py               scan the repository (git ls-files, untracked files too)
       swiftpm-calls.py FILE…         scan these files (reverse validation)
       swiftpm-calls.py --self-test   the cases in swiftpm-cases.py: every form above red, every mention green
"""
import importlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OWN = {Path(__file__).resolve(), Path(__file__).resolve().with_name("swiftpm-cases.py")}
SUBCOMMANDS = {"build", "run", "test", "package"}
# Each --build-system and its value, in a shell command (--build-system X, --build-system=X, quoted, after a continuation).
SYSTEM = re.compile(r"""--build-system(?![\w-])(?:=|(?:[ \t]|\\\n)+)?(["']?)([^\s"';|&)`]*)\1""")
NAME =r"""(?:[^\s;|&()<>'"`]*/)?"""
DRIVER = re.compile(r"""(["']?)""" + NAME + r"""swift\1(?=[ \t]|\\\n)""")
VARIABLE = re.compile(r"""("?)\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?\1(?=[ \t]|\\\n)""")
TOOL = re.compile(NAME + r"""swift-(?:build|run|test|package)(?=[\s;|&)`]|$)""")
HELPER = re.compile(r"""swiftpm(?=[\s;|&)`]|$)""")
SOURCE = re.compile(r"""^[ \t]*(?:\.|source)[ \t]+\S.*[/"' \t]swiftpm\.sh["']?[ \t]*$""")
HEREDOC = re.compile(r"""<<(-?)[ \t]*(?:'([^'\n]+)'|"([^"\n]+)"|\\?([A-Za-z_][\w.-]*))""")
# A quoted string that a shell runs as code: bash -c "…", sh -lc '…', eval "…".
RUNS_STRING = re.compile(r"""(?:^|[\s;|&(`])(?:(?:\S*/)?(?:ba|z|da)?sh(?:[ \t]+-\S+)*[ \t]+-[a-z]*c[a-z]*|eval)[ \t]+$""")
RAW_CALL = re.compile(r"""(?<![\w.-])(?:[\w./~-]*/)?swift[ \t]+(?:build|run|test|package)\b""")
RAW_LIST = re.compile(r"""(["'])(?:[^"'\s]*/)?swift\1\s*,\s*(["'])(?:build|run|test|package)\2""")
RAW_TOOL = re.compile(r"""(?<![\w.-])(?:[\w./~-]*/)?swift-(?:build|run|test|package)\b""")
RAW_PATH = re.compile(r"""(["'])[^"'\s]*/swift\1""")
RAW_FLAG = re.compile(r"""--build-system(?:=|["']?\s*,\s*["']|[ \t]+)native\b""")
RAW_SYSTEM = re.compile(r"""--build-system(?![\w-])(?:=|["']?\s*,\s*["']|[ \t]+)?([\w-]*)""")


class Scan:
    """Findings and counts over one or more files."""

    def __init__(self):
        self.findings = []  # (path, line, message)
        self.helper_calls = 0
        self.helper_files = set()
        self.pinned = []  # (path, line)

    def fail(self, path, line, message):
        self.findings.append((path, line, message))


def skip_blanks(text, i):
    while True:
        if i < len(text) and text[i] in " \t":
            i += 1
        elif text.startswith("\\\n", i):
            i += 2
        else:
            return i


def word_at(text, i):
    """The shell word at i, quotes kept."""
    start, quote = i, None
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\" and quote == '"':
                i += 2
                continue
            if c == quote:
                quote = None
            i += 1
            continue
        if c in "'\"":
            quote = c
        elif c == "\\":
            if text.startswith("\\\n", i):
                break
            i += 1
        elif c in " \t\n;|&()<>`":
            break
        i += 1
    return text[start:i]


def command_end(text, i):
    """Where the simple command that starts at i ends: an unquoted ; | & or newline, a comment, or the ) ` } closing
    the substitution it sits in."""
    start, stack = i, []
    while i < len(text):
        c, top = text[i], (stack[-1] if stack else None)
        if top == "'":
            if c == "'":
                stack.pop()
            i += 1
            continue
        if c == "\\":
            i += 2
            continue
        if top == '"':
            if c == '"':
                stack.pop()
            elif text.startswith("$(", i) or text.startswith("${", i):
                stack.append(text[i:i + 2])
                i += 1
            elif c == "`":
                stack.append("`")
            i += 1
            continue
        if c in "'\"":
            stack.append(c)
        elif text.startswith("$(", i) or text.startswith("${", i):
            stack.append(text[i:i + 2])
            i += 1
        elif c == "(":
            stack.append("(")
        elif c == ")":
            if top not in ("$(", "("):
                return i
            stack.pop()
        elif c == "}" and top == "${":
            stack.pop()
        elif c == "`":
            if top == "`":
                stack.pop()
            elif top is None:
                return i
            else:
                stack.append("`")
        elif top is None and (c in ";|&\n" or (c == "#" and i > start and text[i - 1] in " \t")):
            return i
        i += 1
    return i


def call_at(text, i):
    """(kind, subcommand, segment) when a SwiftPM call starts at i, a word start in shell code; else None."""
    m = HELPER.match(text, i)
    if m:
        return "helper", word_at(text, skip_blanks(text, m.end())).strip("'\""), text[i:command_end(text, i)]
    m = TOOL.match(text, i)
    if m:
        return "tool", m.group(0).rsplit("-", 1)[1], text[i:command_end(text, i)]
    m, by_name = DRIVER.match(text, i), True
    if not m:
        m, by_name = VARIABLE.match(text, i), False
        if not m or "swift" not in m.group(2).lower():
            return None
    after = word_at(text, skip_blanks(text, m.end()))
    # Only the driver by name counts with a quoted or variable subcommand: a variable named for swift is as often a
    # Swift source file passed as an argument ("${WINDOWS_SWIFT}" 'pattern').
    if after.strip("'\"") in SUBCOMMANDS or (by_name and after[:1] in ("$", '"', "'")):
        return "swift", after.strip("'\""), text[i:command_end(text, i)]
    return None


def one_per_call(scan, path, line, text):
    """SwiftPM keeps only the last --target (or --product) of one call: a second one silently builds less."""
    for option in ("--target", "--product"):
        if len(re.findall(option + r"(?![\w-])", text)) > 1:
            scan.fail(path, line, f"more than one {option} in one SwiftPM call: SwiftPM builds only the last; one per call")


def check_call(scan, path, line, kind, segment):
    one_per_call(scan, path, line, segment)
    values = [m.group(2) for m in SYSTEM.finditer(segment)]
    if kind == "helper":
        scan.helper_calls += 1
        if values:
            scan.fail(path, line, "swiftpm adds --build-system native itself: drop the caller's --build-system (SwiftPM takes the last)")
    elif values == ["native"]:
        scan.pinned.append((path, line))
    elif not values:
        scan.fail(path, line, "a SwiftPM call without --build-system native: use scripts/swiftpm.sh's swiftpm (or pass the flag)")
    elif len(values) > 1:
        scan.fail(path, line, "more than one --build-system in one SwiftPM call (SwiftPM takes the last): exactly one, native")
    else:
        scan.fail(path, line, "a SwiftPM call with another build system: only native (scripts/swiftpm.sh)")


def scan_raw(scan, path, lines, first_line, comments, whole_text):
    """Python, Swift and heredoc bodies, line by line."""
    for offset, line in enumerate(lines):
        stripped = line.lstrip()
        if any(stripped.startswith(mark) for mark in comments):
            continue
        number = first_line + offset
        if RAW_CALL.search(line) or RAW_LIST.search(line) or RAW_TOOL.search(line):
            one_per_call(scan, path, number, line)
            values = RAW_SYSTEM.findall(line)
            if not values:
                scan.fail(path, number, "a SwiftPM call without --build-system native on its line (scripts/swiftpm.sh)")
            elif values != ["native"]:
                scan.fail(path, number, "a SwiftPM call whose line has another or a second --build-system: exactly one, native")
        elif RAW_PATH.search(line) and not RAW_FLAG.search(whole_text):
            scan.fail(path, number, "the swift driver by path, and no --build-system native in this file (scripts/swiftpm.sh)")


def scan_shell(scan, path, text, first_line=1):
    """One shell script (or a workflow's run: block starting at first_line)."""
    i, stack, pending, word_start, helper_lines, builds, queries = 0, [], [], True, [], [], []
    line_at = lambda pos: first_line + text.count("\n", 0, pos)
    while i < len(text):
        c, top = text[i], (stack[-1] if stack else None)
        if top == "'":
            if c == "'":
                stack.pop()
                word_start = False
            i += 1
            continue
        if top == '"':
            if c == "\\":
                i += 2
            elif c == '"':
                stack.pop()
                word_start = False
                i += 1
            elif text.startswith("$(", i) or text.startswith("${", i):
                stack.append(text[i:i + 2])
                word_start = True
                i += 2
            elif c == "`":
                stack.append("`")
                word_start = True
                i += 1
            else:
                i += 1
            continue
        if word_start and c not in " \t\n":
            if c == "#" and top != "${":  # ${#name} is a length, not a comment
                while i < len(text) and text[i] != "\n":
                    i += 1
                continue
            if c in "'\"" and RUNS_STRING.search(text[text.rfind("\n", 0, i) + 1:i]):
                end = string_end(text, i)
                scan_shell(scan, path, text[i + 1:end], line_at(i))
                i, word_start = end + 1, False
                continue
            found = call_at(text, i)
            if found:
                kind, subcommand, segment = found
                check_call(scan, path, line_at(i), kind, segment)
                if kind == "helper":
                    helper_lines.append(line_at(i))
                if subcommand == "build":
                    (queries if "--show-bin-path" in segment else builds).append(i)
        if text.startswith("\\\n", i):
            i, word_start = i + 2, True
            continue
        if c == "\\":
            i, word_start = i + 2, False
            continue
        if text.startswith("<<<", i):  # a here-string, not a heredoc
            i, word_start = i + 3, True
            continue
        if text.startswith("<<", i):
            m = HEREDOC.match(text, i)
            if m:
                pending.append((m.group(2) or m.group(3) or m.group(4), m.group(1) == "-"))
                i, word_start = m.end(), False
                continue
        if c == "\n" and pending:
            i = read_heredocs(scan, path, text, i + 1, pending, line_at)
            pending, word_start = [], True
            continue
        if c in "'\"":
            stack.append(c)
            word_start = False
        elif text.startswith("$(", i) or text.startswith("${", i):
            stack.append(text[i:i + 2])
            i, word_start = i + 2, True
            continue
        elif c == "(":
            stack.append("(")
        elif c == ")" and top in ("$(", "("):
            stack.pop()
        elif c == "}" and top == "${":
            stack.pop()
        elif c == "`":
            if top == "`":
                stack.pop()
            else:
                stack.append("`")
        word_start = c in " \t\n;|&(){}!`"
        i += 1
    # Whatever a script takes from the bin path, it built in this run, before asking: products an earlier build left
    # there can be stale (fix round 1: the two GUI smokes copied the App without building it).
    for at in queries:
        if not any(build < at for build in builds):
            scan.fail(path, line_at(at), "asks for the bin path before any build in this script: build what it takes first, in the same run")
    if helper_lines and Path(path).name != "swiftpm.sh":
        sourced = [first_line + n for n, line in enumerate(text.split("\n")) if SOURCE.match(line)]
        if not sourced or min(sourced) > min(helper_lines):
            scan.fail(path, min(helper_lines), "swiftpm is called before (or without) sourcing scripts/swiftpm.sh")
        scan.helper_files.add(path)


def string_end(text, i):
    """The index of the quote that closes the string opening at i."""
    quote, i = text[i], i + 1
    while i < len(text) and text[i] != quote:
        i += 2 if quote == '"' and text[i] == "\\" else 1
    return i


def read_heredocs(scan, path, text, i, pending, line_at):
    """Reads the heredoc bodies that start at i; returns where the code goes on."""
    for delimiter, strip_tabs in pending:
        start, body = line_at(i), []
        while i < len(text):
            end = text.find("\n", i)
            end = len(text) if end < 0 else end
            line = text[i:end]
            i = end + 1
            if (line.lstrip("\t") if strip_tabs else line) == delimiter:
                break
            body.append(line)
        scan_raw(scan, path, body, start, ("#", "//"), "\n".join(body))
    return i


def run_blocks(text):
    """(first line, script) for each run: of a workflow."""
    lines = text.split("\n")
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s*(?:-\s+)?)run:[ \t]*(.*?)[ \t]*$", lines[i])
        if not m:
            i += 1
            continue
        column, value = len(m.group(1)), m.group(2)
        if value in ("|", "|-", "|+", ">", ">-", ">+"):
            body, j = [], i + 1
            while j < len(lines) and (not lines[j].strip() or len(lines[j]) - len(lines[j].lstrip()) > column):
                body.append(lines[j])
                j += 1
            indent = min((len(b) - len(b.lstrip()) for b in body if b.strip()), default=0)
            yield i + 2, "\n".join(b[indent:] for b in body)
            i = j
        else:
            if len(value) > 1 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            yield i + 1, value
            i += 1


def kind_of(path, text):
    name, first = Path(path).name, text.split("\n", 1)[0]
    if path.startswith(".github/workflows/") and name.endswith((".yml", ".yaml")):
        return "workflow"
    if name.endswith(".sh") or (first.startswith("#!") and re.search(r"\b(bash|sh|zsh|dash)\b", first)):
        return "shell"
    if name.endswith(".py") or (first.startswith("#!") and "python" in first):
        return "python"
    return "swift" if name.endswith(".swift") else None


def scan_file(scan, path, text):
    kind = kind_of(path, text)
    if kind == "shell":
        scan_shell(scan, path, text)
    elif kind == "workflow":
        for first_line, script in run_blocks(text):
            scan_shell(scan, path, script + "\n", first_line)
    elif kind in ("python", "swift"):
        scan_raw(scan, path, text.split("\n"), 1, ("#",) if kind == "python" else ("//",), text)


def repository_files():
    listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "--", "scripts", "checks", ".github/workflows"],
                            cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\n")
    return [p for p in listed if p and (ROOT / p).is_file() and (ROOT / p).resolve() not in OWN]


def report(scan, label):
    for path, line, message in scan.findings:
        print(f"✗ {path}:{line}: {message}")
    if scan.findings:
        return 1
    print(f"✓ swiftpm-calls: {label}")
    return 0


def main(arguments):
    if arguments == ["--self-test"]:
        sys.dont_write_bytecode = True
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        cases = importlib.import_module("swiftpm-cases")
        return cases.run(Scan, scan_file, (ROOT / "scripts/swiftpm.sh").read_text(encoding="utf-8"))
    scan = Scan()
    paths = arguments or repository_files()
    for path in paths:
        scan_file(scan, path, (ROOT / path).read_text(encoding="utf-8", errors="replace"))
    if arguments:
        return report(scan, f"{len(paths)} files, {scan.helper_calls} swiftpm calls, {len(scan.pinned)} pinned")
    workflow_pins = [p for p, _ in scan.pinned if p.startswith(".github/workflows/")]
    if not scan.findings and (scan.helper_calls == 0 or not workflow_pins):
        scan.fail("(scan)", 0, f"found {scan.helper_calls} swiftpm calls and {len(workflow_pins)} pinned workflow builds in "
                  f"{len(paths)} files: if the layout changed, change this guard (an empty scan passes everything)")
    return report(scan, f"{len(paths)} files: {scan.helper_calls} calls through scripts/swiftpm.sh in "
                  f"{len(scan.helper_files)} files, {len(scan.pinned)} with the flag written out "
                  f"({len(workflow_pins)} in workflows), none without native")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
