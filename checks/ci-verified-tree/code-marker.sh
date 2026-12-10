# shellcheck shell=bash
# Sourced by checks/ci-verified-tree.sh, section 7 (since 2026-12-10), after section 三; not run on its own.
# scripts/ci-verified-code.sh, which names the code marker in the summary job, prints a code id only when GitHub's
# records of the run attempt's jobs show that every shard ran its checks. The jobs here are listed the way the jobs API
# lists them, a re-run's copied jobs included (checked on run 47517639461, 2026-12-10). Then the summary job's two
# steps for it. Uses docs-merges.sh's new_history and code_of, and the main file's BIN, WORK, WRITER, CASES, SUMMARY,
# SUMMARY_STEPS, CODE_IF, GATE_LINE and fail.

# write_jobs <attempt>, spec lines on stdin: <job name>|<conclusion>|<Run checks step, or ->|<its conclusion>.
# check-all is always listed too, still running.
write_jobs() {
  jq -R -s '{jobs: ([split("\n")[] | select(length > 0) | split("|")
    | {name: .[0], conclusion: .[1], steps: ([{name: "Set up job", conclusion: "success"}]
      + (if .[2] == "-" then [] else [{name: .[2], conclusion: .[3]}] end))}]
    + [{name: "check-all", conclusion: null, steps: [{name: "All shards passed", conclusion: "success"}]}])}' \
    >"${FAKE_DIR}/jobs-500-$1.json"
}
# shards <Run checks conclusion> [how many]: shard jobs 1.. of 5, each a success with that Run checks conclusion.
shards() {
  local i
  for i in $(seq 1 "${2:-5}"); do
    printf 'shard %s/5|success|Run checks (shard %s of 5)|%s\n' "${i}" "${i}" "$1"
  done
}
fresh_jobs() { FAKE_DIR="$(mktemp -d "${WORK}/fake.XXXXXX")"; }
# writer <case> <code|none> [VAR=value…]: the writer as the summary job of run 500 runs it, by default in attempt 1
# of a pull_request run; every GitHub variable it reads is set here, never inherited from the run executing this check.
writer() {
  local name="$1" want="$2" got expected=""
  shift 2
  CASES=$((CASES + 1))
  got="$(cd "${REPO}" && env PATH="${BIN}:/usr/bin:/bin" FAKE_DIR="${FAKE_DIR}" GITHUB_EVENT_NAME=pull_request \
    GITHUB_REF=refs/pull/7/merge GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=500 GITHUB_RUN_ATTEMPT=1 "$@" \
    /bin/bash "${WRITER}" 2>"${FAKE_DIR}/stderr")" || true
  if [ "${want}" = "code" ]; then expected="$(code_of HEAD)"; fi
  if [ "${got}" != "${expected}" ]; then
    fail "scripts/ci-verified-code.sh：「${name}」printed「${got}」, expected「${expected:-nothing}」($(tr '\n' ' ' <"${FAKE_DIR}/stderr"))"
  fi
}

new_history
fresh_jobs; shards success | write_jobs 1
writer "a pull_request run in which all five shards ran their checks" code
if [ "$(cat "${FAKE_DIR}/asked-jobs" 2>/dev/null)" != "repos/o/r/actions/runs/500/attempts/1/jobs?per_page=100" ]; then
  fail "scripts/ci-verified-code.sh should read the jobs of its own run and attempt, it asked for: $(tr '\n' ' ' <"${FAKE_DIR}/asked-jobs" 2>/dev/null)"
fi
fresh_jobs; shards success | write_jobs 1
writer "a full main run (push)" code GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
fresh_jobs; shards success | write_jobs 1
writer "a full main run the slot dispatched" code GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
fresh_jobs; shards success | write_jobs 1
writer "the slot's test of one pull request" code GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/merge-slot/pr-7
fresh_jobs; shards success | write_jobs 1
writer "a dispatch on merge-slot/pr-7-draft (more after the number)" none GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/merge-slot/pr-7-draft
fresh_jobs; shards success | write_jobs 1
writer "a dispatch on merge-slot/pr- (no number)" none GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/merge-slot/pr-
fresh_jobs; shards success | write_jobs 1
writer "a batch's test run" none GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/merge-slot/pr-batch
fresh_jobs; shards success | write_jobs 1
writer "a dispatch on another branch" none GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/topic
fresh_jobs; shards skipped | write_jobs 1
writer "the docs-only fast lane (Run checks skipped in every shard)" none
fresh_jobs; shards skipped | write_jobs 1
writer "a verified main run (Run checks skipped in every shard)" none GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
fresh_jobs
{
  shards skipped 2
  printf 'shard 3/5|success|Run checks (shard 3 of 5)|success\n'
  printf 'shard %s/5|success|Run checks (shard %s of 5)|skipped\n' 4 4 5 5
} | write_jobs 1
writer "a main run in which only shard 3 ran its checks" none GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
fresh_jobs; shards success 4 | write_jobs 1
writer "four of five shards listed" none
fresh_jobs; { shards success 4; printf 'shard 2/5|success|Run checks (shard 2 of 5)|success\n'; } | write_jobs 1
writer "a shard listed twice, shard 5 missing" none
fresh_jobs; { shards success 4; printf 'shard 5/4|success|Run checks (shard 5 of 4)|success\n'; } | write_jobs 1
writer "shard jobs counting different totals" none
fresh_jobs; { shards success 4; printf 'shard 6/5|success|Run checks (shard 6 of 5)|success\n'; } | write_jobs 1
writer "a shard outside 1-5" none
fresh_jobs; { shards success 4; printf 'shard 5/5|failure|Run checks (shard 5 of 5)|success\n'; } | write_jobs 1
writer "a shard job that failed" none
fresh_jobs; { shards success 4; printf 'shard 5/5|success|Run checks (shard 1 of 5)|success\n'; } | write_jobs 1
writer "a shard whose Run checks step names another shard" none
fresh_jobs; { shards success 4; printf 'shard 5/5|success|-|-\n'; } | write_jobs 1
writer "a shard without a Run checks step" none
fresh_jobs; printf '' | write_jobs 1
writer "no shard jobs" none
fresh_jobs; shards success | write_jobs 1
writer "reading the jobs fails" none FAKE_FAIL=1
fresh_jobs
writer "no record of the attempt's jobs" none
fresh_jobs; shards success | write_jobs 1
writer "GITHUB_RUN_ID not set" none GITHUB_RUN_ID=
fresh_jobs
{ shards success 4; printf 'shard 5/5|failure|Run checks (shard 5 of 5)|failure\n'; } | write_jobs 1
shards success | write_jobs 2
writer "a re-run's second attempt, every shard green (copied jobs included)" code GITHUB_RUN_ATTEMPT=2
writer "the same run's first attempt" none GITHUB_RUN_ATTEMPT=1

# The summary job's two steps: the writer after the gate in every green run, without an if (it decides itself from the
# job records), with a token; the upload only when it printed a code id (kept 7 days: the main file counts that with
# the other marker settings).
CODE_STEP="$(awk -F '\037' '$2 == "code" { print $3 "\037" }' <<<"${SUMMARY_STEPS}")"
CODE_UPLOADS="$(awk -F '\037' -v code_if="${CODE_IF}" '$5 ~ /actions\/upload-artifact/ && $3 == code_if' <<<"${SUMMARY_STEPS}" | grep -c . || true)"
if [ "${CODE_STEP}" != "$(printf '\037')" ] || [ "${CODE_UPLOADS}" != "1" ]; then
  fail "check-all needs the step id: code without an if (found if「${CODE_STEP%?}」) and one upload with if: ${CODE_IF} (found ${CODE_UPLOADS}): the writer must run after every green run and decide itself, the upload only with a code id"
fi
WRITER_LINE="$({ grep -nF 'code="$(scripts/ci-verified-code.sh)"' <<<"${SUMMARY}" || true; } | head -1 | cut -d: -f1)"
OUTPUT_LINE="$({ grep -nF 'echo "code=${code}" >> "$GITHUB_OUTPUT"' <<<"${SUMMARY}" || true; } | head -1 | cut -d: -f1)"
CODE_NAME_LINE="$({ grep -nF 'name: verified-code-${{ steps.code.outputs.code }}' <<<"${SUMMARY}" || true; } | head -1 | cut -d: -f1)"
if [ -z "${GATE_LINE}" ] || [ -z "${WRITER_LINE}" ] || [ -z "${OUTPUT_LINE}" ] || [ -z "${CODE_NAME_LINE}" ]; then
  fail "check-all needs code=\"\$(scripts/ci-verified-code.sh)\", echo \"code=\${code}\" >> \"\$GITHUB_OUTPUT\" and the upload named verified-code-\${{ steps.code.outputs.code }}"
elif [ "${WRITER_LINE}" -lt "${GATE_LINE}" ] || [ "${OUTPUT_LINE}" -lt "${WRITER_LINE}" ] || [ "${CODE_NAME_LINE}" -lt "${OUTPUT_LINE}" ]; then
  fail "the code marker comes after the gate (line ${GATE_LINE}), then the writer (${WRITER_LINE}), its output (${OUTPUT_LINE}), the upload (${CODE_NAME_LINE}): before the gate a red run could leave one"
fi
if [ "$({ grep -cF 'GH_TOKEN: ${{ github.token }}' <<<"${SUMMARY}" || true; })" != "1" ]; then
  fail "the writer's step in check-all needs GH_TOKEN: \${{ github.token }} (exactly once): without it gh reads no jobs and no run ever leaves a code marker"
fi
# The marker file names the run and attempt that produced it: a reconciliation reads that attempt's jobs, since a later
# attempt of the same run can be a short one.
if [ "$({ grep -cF '"${GITHUB_RUN_ID}" "${GITHUB_RUN_ATTEMPT}" > "${RUNNER_TEMP}/verified-code.txt"' <<<"${SUMMARY}" || true; })" != "1" ]; then
  fail "the code marker's file must end with the producing run and attempt (\"\${GITHUB_RUN_ID}\" \"\${GITHUB_RUN_ATTEMPT}\" > \"\${RUNNER_TEMP}/verified-code.txt\"): a reconciliation reads that attempt's jobs"
fi

# The optional steps after the gate, both markers' (2026-12-10): the API step and the two uploads give up after a
# minute and continue on error, so a slow API or artifact service never uses up check-all's 5 minutes. One line per
# step of check-all: name␟timeout-minutes␟continue-on-error.
read -r -d '' LIMITS_PROG <<'AWK' || true
/^  check-all:/ { injob = 1; next }
/^  [a-z-]+:/ { injob = 0 }
injob && /^      - / { if (name != "") print name "\037" limit "\037" coe; name = ""; limit = ""; coe = "" }
injob && /^(      - |        )name:/ { line = $0; sub(/^(      - |        )name:[[:space:]]*/, "", line); name = line }
injob && /^        timeout-minutes:/ { limit = $2 }
injob && /^        continue-on-error:/ { coe = $2 }
END { if (name != "") print name "\037" limit "\037" coe }
AWK
STEP_LIMITS="$(awk "${LIMITS_PROG}" "${WORKFLOW}")"
for step in "Leave the verified-tree marker" "Name the verified code" "Leave the verified-code marker"; do
  found="$(awk -F '\037' -v step="${step}" '$1 == step { print $2 "/" $3 }' <<<"${STEP_LIMITS}")"
  if [ "${found}" != "1/true" ]; then
    fail "check-all's step「${step}」needs timeout-minutes: 1 and continue-on-error: true (found「${found:-no such step}」): a slow artifact service or API must cost at most a marker, never the required check's 5 minutes"
  fi
done
