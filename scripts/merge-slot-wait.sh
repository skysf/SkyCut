#!/bin/bash
# Waits for a pull request in the merge slot (docs/build/build-and-packaging.md "Merge slot").
#   exit 0: it is MERGED (the slot also deleted its branch)
#   exit 1: the slot sent it back (the label merge-slot is gone); prints the slot's last comment, which says why
#   exit 2: it was closed without merging
#   exit 3: still waiting when the time limit ran out; run it again
# It also starts the slot when nothing else does (2026-12-05, B97): GitHub starts no label run for a pull request with
# a merge conflict, and the workflow's cron fires far less often than written. From the second poll on (the first
# gives GitHub time to list the label run), while the pull request is open and labeled and no run of merge-slot.yml is
# active, it dispatches merge-slot.yml on main, at most once per call. A failed gh call never dispatches and never
# changes the exit code. checks/MergeSlot/WaitScriptCases.py runs this file against a fake gh.
# Usage: scripts/merge-slot-wait.sh <PR number> [max minutes, default 9] [poll seconds, default 60]
set -uo pipefail
pr="${1:?usage: scripts/merge-slot-wait.sh <PR number> [max minutes] [poll seconds]}"
max_minutes="${2:-9}"
poll="${3:-60}"
deadline=$((SECONDS + max_minutes * 60))
polls=0
started=0
while :; do
  polls=$((polls + 1))
  # "<state> <1 when labeled, else 0>"; a failed call (network) just waits for the next poll.
  if state="$(gh pr view "${pr}" --json state,labels \
    --jq '.state + " " + ([.labels[].name | select(. == "merge-slot")] | length | tostring)' 2>/dev/null)"; then
    case "${state}" in
      "MERGED "*) echo "#${pr} is merged"; exit 0 ;;
      "CLOSED "*) echo "#${pr} was closed without merging" >&2; exit 2 ;;
      "OPEN 0")
        echo "#${pr} is not in the merge slot (no label merge-slot). The slot's last comment:" >&2
        gh pr view "${pr}" --json comments \
          --jq '[.comments[] | select(.body | startswith("**Merge slot:**"))] | last | .body // "(none yet)"' >&2
        exit 1 ;;
    esac
  else
    state=""
  fi
  if [ "${state}" = "OPEN 1" ] && [ "${polls}" -ge 2 ] && [ "${started}" -eq 0 ]; then
    # Active means any status but completed: queued, in_progress, waiting, pending, requested. A run whose job waits
    # for the slot's concurrency group is one of them. A failed call leaves this empty: no dispatch.
    active="$(gh run list --workflow merge-slot.yml --limit 50 --json status \
      --jq '[.[] | select(.status != "completed")] | length' 2>/dev/null)" || active=""
    if [ "${active}" = "0" ]; then
      started=1
      if gh workflow run merge-slot.yml --ref main >/dev/null 2>&1; then
        echo "#${pr}: no merge-slot run was active, so this started one (gh workflow run merge-slot.yml --ref main)"
      else
        echo "#${pr}: no merge-slot run was active and starting one failed; the next call tries again" >&2
      fi
    fi
  fi
  if [ "${SECONDS}" -ge "${deadline}" ]; then
    echo "#${pr} is still in the merge slot after ${max_minutes} minutes; run this again" >&2
    exit 3
  fi
  sleep "${poll}"
done
