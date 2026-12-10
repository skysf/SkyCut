"""Helpers for scripts/release-smoke/run.sh (the release DMG smoke on the oldest supported macOS).

  probe.py feed <feed.json>          prints version, dmg_url, dmg_sha256, dmg_size and minimum_macos, one per line
  probe.py dylibs <Mach-O binary>    lists its strong and weak library dependencies and whether each loads here
  probe.py mcp <expected version>    reads skycut-mcp's replies to initialize (id 1) and tools/list (id 2) on stdin

`dylibs` is information, never a failure: the launch is the test. A weak dependency that doesn't load here leaves the
App starting without it, and only code behind an availability check may use it. `feed` and `mcp` exit 1 on a problem.
"""
import ctypes
import json
import os
import subprocess
import sys


def feed(path):
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    for key in ("version", "dmg_url", "dmg_sha256", "dmg_size", "minimum_macos"):
        value = data.get(key)
        if value is None or isinstance(value, (dict, list)):
            print(f"the feed has no usable {key}", file=sys.stderr)
            return 1
        print(value)
    return 0


def load_commands(binary):
    listing = subprocess.run(["otool", "-l", binary], capture_output=True, text=True, check=True).stdout
    dependencies, rpaths, command = [], [], None
    for line in listing.splitlines():
        line = line.strip()
        if line.startswith("cmd "):
            command = line[4:].strip()
        elif line.startswith("name ") and command in ("LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB"):
            dependencies.append(("weak" if command == "LC_LOAD_WEAK_DYLIB" else "strong", line[5:].rsplit(" (offset", 1)[0]))
        elif line.startswith("path ") and command == "LC_RPATH":
            rpaths.append(line[5:].rsplit(" (offset", 1)[0])
    return dependencies, rpaths


def candidates(name, rpaths, folder):
    for prefix in ("@loader_path/", "@executable_path/"):
        if name.startswith(prefix):
            return [os.path.join(folder, name[len(prefix):])]
    if name.startswith("@rpath/"):
        rest = name[len("@rpath/"):]
        return [os.path.join(r.replace("@loader_path", folder).replace("@executable_path", folder), rest) for r in rpaths]
    return [name]


def dylibs(binary):
    dependencies, rpaths = load_commands(binary)
    folder = os.path.dirname(os.path.realpath(binary))
    missing = 0
    for kind, name in dependencies:
        loaded = None
        for path in candidates(name, rpaths, folder):
            try:
                ctypes.CDLL(path, mode=os.RTLD_LAZY)
                loaded = path
                break
            except OSError:
                continue
        if loaded is None:
            missing += 1
        where = "" if loaded in (None, name) else f" (as {loaded})"
        verdict = f"loads{where}" if loaded else "does NOT load on this macOS"
        print(f"  {kind:6} {name}: {verdict}")
    weak = sum(1 for kind, _ in dependencies if kind == "weak")
    print(f"  {len(dependencies)} libraries ({weak} weak), {missing} not loadable here; rpaths: {', '.join(rpaths) or 'none'}")
    return 0


def mcp(expected):
    replies = {}
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            print(f"✗ skycut-mcp wrote a line that is not JSON: {line[:200]}", file=sys.stderr)
            return 1
        if isinstance(message, dict) and "id" in message:
            replies[message["id"]] = message
    info = replies.get(1, {}).get("result", {}).get("serverInfo", {})
    tools = replies.get(2, {}).get("result", {}).get("tools", [])
    print(f"  serverInfo: name {info.get('name')!r}, version {info.get('version')!r}; tools/list: {len(tools)} tools")
    problems = []
    if info.get("name") != "skycut":
        problems.append("initialize should name the server skycut")
    if info.get("version") != expected:
        problems.append(f"initialize should report version {expected}")
    if not tools:
        problems.append("tools/list should list at least one tool")
    for problem in problems:
        print(f"✗ {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    command, argument = (sys.argv[1:3] + ["", ""])[:2]
    handlers = {"feed": feed, "dylibs": dylibs, "mcp": mcp}
    if command not in handlers or not argument:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(handlers[command](argument))
