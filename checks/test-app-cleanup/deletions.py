"""Part of checks/test-app-cleanup.sh: print every line in scripts/ and checks/ (shell, Python or Swift, tracked or not yet)
that deletes something under a Library folder, outside the two functions allowed to: remove_test_app_folders in
scripts/test-app-cleanup.sh and delete_test_defaults_now in scripts/test-defaults-cleanup.sh
(docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md). Only those functions' bodies are exempt, not their files.

A line deletes when it runs rm, rmdir or unlink (also with a path in front, like /bin/rm), find -delete, shutil.rmtree,
os.remove / unlink / rmdir, Path.unlink / rmdir, or FileManager's removeItem / trashItem. It names a Library folder when it
holds the word Library, a home folder ($HOME, ~/, NSHomeDirectory, homeDirectoryForCurrentUser, Path.home(), expanduser),
macOS's lookup of Application Support, Caches or Library, or a name assigned any of these (through other such names too).
A shell line continued with a backslash is read whole; comments are not read.

`--self-test` runs the cases the guard must tell apart, the reverse pair among them: the same deletion in a launcher and in
another function of the shared script is reported, inside remove_test_app_folders it is not. Run from the repository root;
prints nothing when the rule holds.
"""
import pathlib
import re
import shlex
import subprocess
import sys

ALLOWED = {"scripts/test-app-cleanup.sh": {"remove_test_app_folders"},
           "scripts/test-defaults-cleanup.sh": {"delete_test_defaults_now"}}
SELF = "checks/test-app-cleanup/deletions.py"  # this scanner: its patterns and samples are not deletions
LIBRARY = re.compile(r'\bLibrary\b|\$\{?HOME\b|~/|NSHomeDirectory|homeDirectoryForCurrentUser|Path\.home\(|expanduser\('
                     r'|applicationSupportDirectory|cachesDirectory|libraryDirectory')
DELETING = {
    ".sh": re.compile(r'(^|[;&|(`\s])(\S*/)?(rm|rmdir|unlink)(\s|$)|\s-delete(\s|$)'),
    ".py": re.compile(r'rmtree|os\.(remove|unlink|rmdir)\(|\.(unlink|rmdir)\(|(^|[\'"\s,\[])(\S*/)?(rm|rmdir)[\'"]'),
    ".swift": re.compile(r'removeItem\(|trashItem\(|\bunlink\(|\brmdir\('),
}
ASSIGNED = {
    ".sh": re.compile(r'^\s*(?:local\s+|export\s+|readonly\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$'),
    ".py": re.compile(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)(.*)$'),
    ".swift": re.compile(r'^\s*(?:(?:private|fileprivate|static)\s+)*(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)[^=]*=(.*)$'),
}


def code_lines(name, text):
    """(number, code) for each logical line, comments cut and shell continuations joined (numbered by their first line)."""
    suffix = pathlib.PurePath(name).suffix
    pending, first = "", 0
    for number, raw in enumerate(text.splitlines(), 1):
        if suffix == ".swift":
            code = raw.split("//", 1)[0]
        elif raw.lstrip().startswith("#"):
            code = ""
        else:
            code = re.split(r'\s#', raw, maxsplit=1)[0]
        if suffix == ".sh" and code.rstrip().endswith("\\"):
            pending, first = pending + code.rstrip()[:-1] + " ", first or number
            continue
        yield (first or number), pending + code
        pending, first = "", 0


def allowed_lines(name, text):
    """Line numbers inside the bodies of this file's allowed shell functions."""
    inside, lines = False, set()
    for number, raw in enumerate(text.splitlines(), 1):
        start = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{', raw)
        if start:
            inside = start.group(1) in ALLOWED.get(name, set())
        if inside:
            lines.add(number)
        if raw.startswith("}"):
            inside = False
    return lines


def assignments(suffix, code):
    """(name, value) pairs a line assigns; a shell line may assign several (local a="x" b="y")."""
    if suffix == ".sh":
        words = re.sub(r'^\s*(local|export|readonly)\s+', '', code)
        if re.match(r'^\s*[A-Za-z_][A-Za-z0-9_]*=', words):
            try:
                return [tuple(word.split("=", 1)) for word in shlex.split(words, posix=True)
                        if re.match(r'^[A-Za-z_][A-Za-z0-9_]*=', word)]
            except ValueError:
                pass
    match = ASSIGNED[suffix].match(code)
    return [(match.group(1), match.group(2))] if match else []


def mentions(code, names):
    return any(re.search(r'(\$\{?|\b)' + re.escape(name) + r'\b', code) for name in names)


def offenders(name, text):
    suffix = pathlib.PurePath(name).suffix
    if suffix not in DELETING:
        return
    lines = list(code_lines(name, text))
    held, grew = set(), True
    while grew:
        grew = False
        for _, code in lines:
            for target, value in assignments(suffix, code):
                if target not in held and (LIBRARY.search(value) or mentions(value, held)):
                    held.add(target)
                    grew = True
    exempt = allowed_lines(name, text)
    for number, code in lines:
        if number in exempt or not DELETING[suffix].search(code):
            continue
        if LIBRARY.search(code) or mentions(code, held):
            yield f"{name}:{number}: {code.strip()}"


SAMPLES = [  # (file name, text, reported?)
    ("scripts/launcher.sh", 'rm -rf "$HOME/Library/Caches/$ID"\n', True),
    ("scripts/test-app-cleanup.sh", 'other_function() {\n  rm -rf "$HOME/Library/Caches/$ID"\n}\n', True),
    ("scripts/test-app-cleanup.sh", 'remove_test_app_folders() {\n  rm -rf "$HOME/Library/Caches/$ID"\n}\n', False),
    ("scripts/launcher.sh", 'rm -rf \\\n  "$HOME/Library/Caches/$ID"\n', True),
    ("scripts/launcher.sh", '/bin/rm -rf "${HOME}/Library/Caches/x"\n', True),
    ("scripts/launcher.sh", 'LIB="$HOME/Library"\nX="$LIB/Caches"\nrm -rf "$X/y"\n', True),
    ("scripts/launcher.sh", 'f() {\n  local base="$1" home="$HOME/Library"\n  rm -rf "${home}/Caches/x"\n}\n', True),
    ("scripts/launcher.sh", 'f() {\n  local base="$1" home="$HOME/Library"\n  rm -rf "${base}/x"\n}\n', False),
    ("scripts/launcher.sh", 'find ~/Library/Preferences -name "x*" -delete\n', True),
    ("checks/X/Main.swift",
     'try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])\n', True),
    ("checks/X/run.py", 'shutil.rmtree(Path.home() / "Library" / "Caches")\n', True),
    ("checks/X/run.py", 'subprocess.run(["/bin/rm", "-rf", str(Path.home() / "Library")])\n', True),
    ("scripts/launcher.sh", 'ROOT="$(mktemp -d)"\nrm -rf "${ROOT}"\nrm -f "$D/server.pid"\n', False),
    ("scripts/launcher.sh", '# rm -rf "$HOME/Library/Caches"\n', False),
]


def self_test():
    wrong = [f"{name}: {text!r} reported={not expected}" for name, text, expected in SAMPLES
             if bool(list(offenders(name, text))) != expected]
    for line in wrong:
        print(f"self-test: {line}")
    return not wrong


def main():
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(0 if self_test() else 1)
    files = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "scripts", "checks"],
                           capture_output=True, text=True, check=True).stdout.split("\n")
    for name in sorted(set(files)):
        if name == SELF or not pathlib.Path(name).is_file():
            continue
        for line in offenders(name, pathlib.Path(name).read_text(errors="replace")):
            print(line)


if __name__ == "__main__":
    main()
