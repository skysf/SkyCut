#!/usr/bin/env bash
# CI (summary job check-all, after every shard passed): names the code this run attempt checked in full.
#
# Prints the checkout's code id (scripts/ci-docs-only.sh --code-id: the tree without the docs whitelist) when GitHub's
# records of this attempt's jobs show that every shard ran its checks: each of the n jobs "shard i/n" succeeded, with
# its step "Run checks (shard i of n)" concluded success. Otherwise it prints nothing and says why on stderr. The
# summary job then leaves the marker verified-code-<id>, kept 7 days; a docs-only merge's main run takes it as proof
# that the code it inherits passed every check (scripts/ci-verified-tree.sh; docs/build/build-and-packaging.md "CI").
#
# Nothing, so no marker, for: a docs-only fast lane and a verified main run (their shards skip "Run checks"), a run in
# which only some shards ran them, a batch's test run (merge-slot/pr-batch: main's run after a batch stays in full), a
# dispatch on another branch, a missing gh or variable, an API error. A missing marker costs one full run on main; a
# false one would let untested code through (checks/ci-verified-tree.sh pins each case).
#
# Usage (repository root; gh on PATH, GH_TOKEN with actions: read, and GitHub's GITHUB_* variables):
#   scripts/ci-verified-code.sh
set -uo pipefail

note() {
  echo "ci-verified-code: $*" >&2
}
none() {
  note "$* -> no code marker"
  exit 0
}

case "${GITHUB_EVENT_NAME:-}:${GITHUB_REF:-}" in
  pull_request:* | push:refs/heads/main | workflow_dispatch:refs/heads/main) ;;
  workflow_dispatch:refs/heads/merge-slot/pr-batch) none "a batch's test run (main's run after a batch runs in full)" ;;
  workflow_dispatch:refs/heads/merge-slot/pr-*)
    # The slot's test of one pull request: the whole suffix is its number.
    case "${GITHUB_REF#refs/heads/merge-slot/pr-}" in
      '' | *[!0-9]*) none "a dispatch on ${GITHUB_REF} is not the slot's test of one pull request" ;;
    esac ;;
  *) none "event ${GITHUB_EVENT_NAME:-unset} on ${GITHUB_REF:-unset} is not a run that tests what lands" ;;
esac
REPO="${GITHUB_REPOSITORY:-}"
RUN="${GITHUB_RUN_ID:-}"
ATTEMPT="${GITHUB_RUN_ATTEMPT:-}"
if [ -z "${REPO}" ] || [ -z "${RUN}" ] || [ -z "${ATTEMPT}" ]; then
  none "GITHUB_REPOSITORY, GITHUB_RUN_ID or GITHUB_RUN_ATTEMPT is not set"
fi
command -v gh >/dev/null 2>&1 || none "gh is not on PATH"

# One line per job of this attempt (jobs a re-run copied from an earlier attempt included): its name, its conclusion
# and its "Run checks (…)" steps with their conclusions.
JOBS="$(gh api "repos/${REPO}/actions/runs/${RUN}/attempts/${ATTEMPT}/jobs?per_page=100" \
  --jq '.jobs[] | [.name, (.conclusion // "-"), ([.steps[]? | select(.name | startswith("Run checks (")) | (.name + "=" + (.conclusion // "-"))] | join(";"))] | @tsv' 2>/dev/null)" \
  || none "reading the jobs of run ${RUN} attempt ${ATTEMPT} failed"

TOTAL=""
SEEN=" "
COUNT=0
while IFS="$(printf '\t')" read -r name conclusion steps; do
  case "${name}" in
    'shard '*) ;;
    *) continue ;;
  esac
  number="${name#shard }"
  index="${number%%/*}"
  of="${number#*/}"
  case "${index}" in '' | *[!0-9]*) none "job「${name}」is not named shard <i>/<n>" ;; esac
  case "${of}" in '' | *[!0-9]*) none "job「${name}」is not named shard <i>/<n>" ;; esac
  if [ -n "${TOTAL}" ] && [ "${TOTAL}" != "${of}" ]; then none "the shard jobs count ${TOTAL} and ${of} shards"; fi
  TOTAL="${of}"
  if [ "${index}" -lt 1 ] || [ "${index}" -gt "${of}" ]; then none "job「${name}」is outside 1-${of}"; fi
  case "${SEEN}" in *" ${index} "*) none "shard ${index} is listed twice" ;; esac
  SEEN="${SEEN}${index} "
  COUNT=$((COUNT + 1))
  [ "${conclusion}" = "success" ] || none "${name} ended ${conclusion}"
  if [ "${steps}" != "Run checks (shard ${index} of ${of})=success" ]; then
    none "${name} did not run its checks (${steps:-no Run checks step})"
  fi
done <<<"${JOBS}"
[ -n "${TOTAL}" ] || none "run ${RUN} attempt ${ATTEMPT} lists no shard jobs"
[ "${COUNT}" = "${TOTAL}" ] || none "run ${RUN} attempt ${ATTEMPT} lists ${COUNT} of ${TOTAL} shard jobs"

CODE="$(/bin/bash "$(dirname "$0")/ci-docs-only.sh" --code-id HEAD)" || none "cannot compute the code id of HEAD"
[ -n "${CODE}" ] || none "the code id of HEAD is empty"
note "all ${TOTAL} shards of run ${RUN} attempt ${ATTEMPT} ran their checks: code ${CODE} verified"
echo "${CODE}"
