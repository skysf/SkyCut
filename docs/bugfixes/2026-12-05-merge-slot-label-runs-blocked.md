# 2026-12-05 GitHub blocked the merge slot's label runs

## Symptom

- From 2026-12-03 every run that the `merge-slot` label started ended in `startup_failure` with no job: nine of nine,
  one per PR from #580 to #588 (the first 47028377319 on 12-03 at 03:32 UTC, the last 47502882774 on 12-05).
- The labeled PRs sat in the queue. Each merge needed `gh workflow run merge-slot.yml --ref main` once by hand; every
  dispatched run worked, and the PR merged a minute or two later.
- `gh run view` said only that it was likely a workflow file issue, but nothing under `.github/workflows/` had
  changed since 11-25. The last label run that worked was 46267791137 on 11-29; no label run happened between then and
  12-03.
- The safety-net cron (`17,47 * * * *`) didn't pick the PRs up either: GitHub fired it every 5 to 27 hours between
  11-28 and 12-05 instead of twice an hour.

## Root cause

- `merge-slot.yml` started on `pull_request_target`. GitHub added a default Actions event policy that blocks that
  event in public repositories without an event policy of their own. It ran in evaluate mode first and was enforced
  on 2026-12-02 ([GitHub: "Default policy for pull_request_target"](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target)).
  Private and internal repositories are exempt. GitHub's advice: move a workflow that doesn't need the event to a
  safer one such as `pull_request`, and allow the event through a policy only when it is necessary.
- The reason shows only on the run's page, as its one annotation. A run that fails at startup has no job and no log,
  and `gh run view` doesn't print the annotation. The repository is public, so `curl` of the page
  (`https://github.com/skysf/SkyCut/actions/runs/47502882774`) shows it: "GitHub restricts `pull_request_target` on
  public repositories by default. To allow the event trigger, configure an Actions policy."
- Ruled out on 12-05: no workflow change since 11-25; Actions allow all actions, the default token is read-only and the
  ruleset `protect-main` last changed on 08-08; every `pull_request` run of `checks.yml` since 11-28 started;
  dispatched and scheduled runs of `merge-slot.yml` worked.
- The slot had no fallback that didn't depend on GitHub's schedule: the cron was meant to pick up a lost label event,
  and it fired a few times a day.

## Fix

The user's call on 2026-12-05, between moving to `pull_request` (A) and an Actions policy that allows the old event
(B): 「修法用说明里的 A，不用再和我讨论」.

- `.github/workflows/merge-slot.yml`: a label starts the slot through `pull_request` with `types: [labeled]`, and the
  job's `if` names `pull_request`. `concurrency`, `permissions`, `workflow_dispatch` and `schedule` are unchanged. The
  header says why not the base-branch variant (the file avoids its name, see Verification) and what a `pull_request`
  run may do:
  - it takes the file from the PR's merge commit, so a PR that edits it runs its own copy;
  - a branch of this repository gets the declared write token, which is no new power: such a branch already runs
    `checks.yml` on `pull_request` and could add any workflow;
  - a fork's PR gets a read-only token and no secrets, so it can merge nothing;
  - as written, the job still checks out main and runs main's `scripts/merge-slot.py`, which never looks at the slot
    workflow's own event.
- Why `pull_request` rather than a policy: GitHub advises it for a workflow that doesn't need the old event, and this
  one doesn't. Every PR here comes from a branch of this repository (none of the last 100 came from a fork), and
  `pull_request` needs no opt-out of a protection on a public repository and works the same if the repository goes
  private.
- `scripts/merge-slot-wait.sh` starts the slot when nothing else does. From its second poll, while the PR is open and
  labeled and no run of `merge-slot.yml` is active, it dispatches the workflow on main, at most once per call. Active
  means any status but `completed`: queued, in_progress, waiting, pending, requested. A failed `gh` call never
  dispatches and never changes the exit code. It covers:
  - a PR with a merge conflict: GitHub starts no `pull_request` run for it, since it needs the merge commit, while the
    old event ran and the slot sent the PR back with the conflict comment;
  - the cron firing a few times a day;
  - a PR last pushed before this change, whose merge commit may still hold the old file (GitHub refreshes it for new
    commits, not when main moves: [the stale test merge](2026-11-20-merge-slot-waits-for-stale-test-merge.md)), so it
    may start no label run.
- The long-term rules ("Starting it", "Safety", "Cost") are in
  [Build and packaging "Merge slot"](../build/build-and-packaging.md); the checks are in the
  [check catalog](../testing/check-catalog.md).

## Verification

- `python3 checks/MergeSlot/MergeSlotChecks.py`: 544 cases green (524 on main).
  - New pins on `merge-slot.yml`: `pull_request` with `types: [labeled]` only, its `if`, and the old event's name
    nowhere in the file, comments included. Plain substring on the whole file, so the header explains the trigger
    without that name.
  - New `checks/MergeSlot/WaitScriptCases.py` (18 scenarios): the wait script runs under `/bin/bash` against a fake
    `gh` (`FakeGh.py`) whose `--jq` goes through the real `jq`, with only the fake and the system folders on `PATH`.
- Before the fix: main's `merge-slot.yml` and wait script under the new checks give 11 failures.
- Reverse verification: 16 mutations each turned it red, from the old trigger back to a failed dispatch retried in the
  same call; the list is in the build doc's "Merge slot".
- Against GitHub, read-only: the wait script's `gh run list` command, run alone under `/bin/bash`, answered `0`; the
  script exited 0 at its first poll on the merged #588.
- Seen on GitHub on 2026-12-05:
  - labeling #589 once (11:26:57Z) started two runs: its own copy of the file (event `pull_request`, run 47514521258)
    started, and main's script sent it back at once with the by-hand comment because it changes
    `.github/workflows/`; main's copy (the old event, run 47514521912) failed at startup; no checks run was spent;
  - #589 was merged by hand as 3a3c2fd2; main's push run 47515064576 passed on the verified-tree path;
  - after the merge, the PR that adds these lines started its slot run on `pull_request` when labeled, and the slot
    merged it with nobody starting the slot by hand.

## Lessons

- A run that fails at startup names its reason only in the annotation on its page; `gh run view` and the run's log
  don't have it. Read the page (`curl` works on a public repository) before suspecting the workflow file.
- A platform can take an event away from a workflow that didn't change. When one stops at startup, read the platform's
  notes for that event first.
- Prefer the event that needs no opt-out of a platform protection: an opt-out is a setting someone has to remember,
  and it moves with the repository's visibility.
- A safety net on the platform's schedule isn't one: GitHub's cron fired a few times a day. The script that waits for
  the result is the one that knows it is waiting, so it starts the run.
