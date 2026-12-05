"""A stand-in for the gh CLI, for WaitScriptCases.py: it answers the calls scripts/merge-slot-wait.sh makes, poll by
poll, from a scenario, and logs every call. --jq goes through the real jq, so the script's own filters are tested.

Run as `python3 -I -B FakeGh.py <gh arguments>` (WaitScriptCases.py puts a two-line `gh` wrapper on PATH). Environment:
- FAKE_GH_SCENARIO: a JSON file {"pr": "7", "comments": [bodies], "polls": [poll, ...]}, where a poll is
  {"state": "OPEN", "labels": [names], "runs": [statuses of merge-slot.yml's runs, newest first] or null (the call
  fails), "state_fails": bool, "dispatch_fails": bool};
- FAKE_GH_LOG: one JSON line per call, {"kind", "poll", "argv"};
- FAKE_GH_JQ: jq's path.
A poll is one `gh pr view <pr> --json state,labels` call; every other call is answered from the current poll, and the
last poll repeats. A call the script isn't meant to make is logged as "unexpected" and fails.
"""
import json
import os
import subprocess
import sys


def parse(argv):
    """(positional words, {--flag: value}); takes both `--flag value` and `--flag=value`."""
    words, flags, i = [], {}, 0
    while i < len(argv):
        name, eq, value = argv[i].partition("=")
        if name.startswith("--"):
            if not eq:
                i += 1
                value = argv[i] if i < len(argv) else ""
            flags[name] = value
        else:
            words.append(argv[i])
        i += 1
    return words, flags


def kind_of(words, flags, pr):
    query = set(flags) == {"--json", "--jq"}
    if words == ["pr", "view", pr] and query and flags["--json"] == "state,labels":
        return "state"
    if words == ["pr", "view", pr] and query and flags["--json"] == "comments":
        return "comments"
    if (words == ["run", "list"] and set(flags) <= {"--workflow", "--limit", "--json", "--jq"}
            and flags.get("--workflow") == "merge-slot.yml" and flags.get("--json") == "status"):
        return "runs"
    if words == ["workflow", "run", "merge-slot.yml"] and flags == {"--ref": "main"}:
        return "dispatch"
    return "unexpected"


def answer(data, flags):
    """Prints data the way gh does: through --jq when given (strings raw, like gh's), else as JSON."""
    if "--jq" not in flags:
        print(json.dumps(data))
        return 0
    done = subprocess.run([os.environ["FAKE_GH_JQ"], "-r", flags["--jq"]], input=json.dumps(data), text=True,
                          capture_output=True)
    sys.stdout.write(done.stdout)
    sys.stderr.write(done.stderr)
    return done.returncode


def main(argv):
    with open(os.environ["FAKE_GH_SCENARIO"], encoding="utf-8") as source:
        scenario = json.load(source)
    log = os.environ["FAKE_GH_LOG"]
    calls = []
    if os.path.exists(log):
        with open(log, encoding="utf-8") as source:
            calls = [json.loads(line) for line in source]
    words, flags = parse(argv)
    kind = kind_of(words, flags, scenario["pr"])
    poll = sum(1 for call in calls if call["kind"] == "state") + (kind == "state")
    entry = scenario["polls"][min(max(poll, 1), len(scenario["polls"])) - 1]
    with open(log, "a", encoding="utf-8") as out:
        out.write(json.dumps({"kind": kind, "poll": poll, "argv": argv}) + "\n")
    if kind == "state":
        if entry.get("state_fails"):
            print("error connecting to api.github.com", file=sys.stderr)
            return 1
        return answer({"state": entry["state"], "labels": [{"name": name} for name in entry["labels"]]}, flags)
    if kind == "comments":
        return answer({"comments": [{"body": body} for body in scenario["comments"]]}, flags)
    if kind == "runs":
        if entry["runs"] is None:
            print("HTTP 502: Server Error", file=sys.stderr)
            return 1
        return answer([{"status": status} for status in entry["runs"]][:int(flags.get("--limit", "20"))], flags)
    if kind == "dispatch":
        if entry.get("dispatch_fails"):
            print("HTTP 500: Internal Server Error", file=sys.stderr)
            return 1
        print("Created workflow_dispatch event for merge-slot.yml at main")
        return 0
    print(f"fake gh: the wait script isn't meant to call gh {' '.join(argv)}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
