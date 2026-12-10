# shellcheck shell=bash
# Sourced by checks/ci-verified-tree.sh, section 4 (since 2026-12-10); not run on its own. A docs-only merge's main run
# is short only when its own run scanned its exact tree and a green run in which every shard ran its checks tested the
# same code. Each case builds a real history and plays its runs into the fake gh with the markers checks.yml leaves:
# a green pull_request or slot test run leaves the tree marker of the commit it checked out, and the code marker when it
# ran in full; a green full main run leaves only the code marker; a red or cancelled run leaves none.
# Uses the main file's REPO, FAKE_DIR, WORK, CLASSIFIER, GOOD_PATH, NOW, OLD, git_in, run_record, expect and fail.

WEEK_OLD="$(date -u -v-170H +%Y-%m-%dT%H:%M:%SZ)"
tree_of() { git -C "${REPO}" rev-parse "$1^{tree}"; }
head_of() { git -C "${REPO}" rev-parse "$1"; }
# code_of <commit>: its code id as the summary job names it, once per commit (the decision script computes its own).
code_of() {
  local sha memo
  sha="$(head_of "$1")"
  memo="${WORK}/code-of-${sha}"
  if [ ! -s "${memo}" ]; then
    (cd "${REPO}" && /bin/bash "${CLASSIFIER}" --code-id "${sha}") >"${memo}" || echo "no-code-id" >"${memo}"
  fi
  cat "${memo}"
}

# new_history: a fresh repository (code and notes on main; B0 is its first commit) and a fresh fake GitHub.
new_history() {
  REPO="$(mktemp -d "${WORK}/history.XXXXXX")"
  FAKE_DIR="$(mktemp -d "${WORK}/fake.XXXXXX")"
  git_in init -q -b main
  mkdir -p "${REPO}/Sources" "${REPO}/docs"
  echo 'let app = 1' >"${REPO}/Sources/app.swift"
  echo '# Notes' >"${REPO}/docs/notes.md"
  git_in add -A
  git_in commit -q -m base
  B0="$(head_of main)"
}
# branch_off <branch> <from> <file> <text>: a pull request's head, one commit on <from> that writes <file>.
branch_off() {
  git_in checkout -q -b "$1" "$2"
  mkdir -p "$(dirname "${REPO}/$3")"
  echo "$4" >"${REPO}/$3"
  git_in add -A
  git_in commit -q -m "$1"
}
# merged <base> <head branch>: the merge of the head into <base>, as `gh pr merge --merge` makes it on main and GitHub
# makes a pull request's test merge (a marker only cares about its tree, a slot test also about its parents).
merged() {
  git_in checkout -q --detach "$1"
  git_in merge -q --no-ff -m "merge $2" "$2"
  head_of HEAD
}
# leave <artifact name> <run id> <head>: that run uploaded one more artifact of that name.
leave() {
  local file="${FAKE_DIR}/artifacts-$1.json"
  [ -f "${file}" ] || echo '{"artifacts":[]}' >"${file}"
  jq --arg name "$1" --argjson id "$2" --arg head "$3" \
    '.artifacts += [{name: $name, expired: false, workflow_run: {id: $id, head_sha: $head, repository_id: 1, head_repository_id: 1}}]' \
    "${file}" >"${file}.next"
  mv "${file}.next" "${file}"
}
# pr_run <id> <checked-out commit> <head branch> <full|scan> [conclusion]: a pull_request run of the head on GitHub's test
# merge <checked-out commit>.
pr_run() {
  local head
  head="$(head_of "$3")"
  run_record "run-$1.json" "${GOOD_PATH}" pull_request completed "\"${5:-success}\"" "${head}" o/r o/r "${NOW}" "$3"
  if [ "${5:-success}" != "success" ]; then return 0; fi
  leave "verified-tree-$(tree_of "$2")" "$1" "${head}"
  if [ "$4" = "full" ]; then leave "verified-code-$(code_of "$2")" "$1" "${head}"; fi
}
# slot_test <id> <test commit> <full|scan|batch-code> [branch]: the merge slot's test run on merge-slot/pr-7 (or
# merge-slot/pr-batch); the test commit's parents come from git. A batch's run leaves no code marker (the writer
# refuses); batch-code plays an older writer that left one anyway, which must not count either.
slot_test() {
  run_record "run-$1.json" "${GOOD_PATH}" workflow_dispatch completed '"success"' "$2" o/r o/r "${NOW}" "${4:-merge-slot/pr-7}"
  git -C "${REPO}" rev-list --parents -n 1 "$2" | jq -R '{parents: (split(" ")[1:] | map({sha: .}))}' >"${FAKE_DIR}/commit-$2.json"
  leave "verified-tree-$(tree_of "$2")" "$1" "$2"
  if [ "$3" = "full" ] || [ "$3" = "batch-code" ]; then leave "verified-code-$(code_of "$2")" "$1" "$2"; fi
}
# main_run <id> <main commit> <full|short> <conclusion>: main's own run of the commit.
main_run() {
  run_record "run-$1.json" "${GOOD_PATH}" push completed "\"$4\"" "$2" o/r o/r "${NOW}" main
  if [ "$3" = "full" ] && [ "$4" = "success" ]; then leave "verified-code-$(code_of "$2")" "$1" "$2"; fi
}
# decide <case> <want> <merge> [VAR=value…]: main's run of that merge commit.
decide() {
  local name="$1" want="$2"
  git_in checkout -q --detach "$3"
  shift 3
  expect "${name}" "${want}" "$@"
}
asked_for() { grep -qxF "$1" "${FAKE_DIR}/asked-names" 2>/dev/null; }

# ---- 1. The 2026-11-17 gap ----
# Code merge C lands after main moved, so no run tested its tree; its main run is cancelled by docs merge D, whose own
# fast lane scanned D's exact tree. D's code is C's, and no green run ever tested it in full: D runs in full.
new_history
branch_off code "${B0}" Sources/app.swift 'let app = 2'
pr_run 11 "$(merged "${B0}" code)" code full # C's pull request run, on main as it was then
branch_off other "${B0}" Sources/lib.swift 'let lib = 1'
M1="$(merged "${B0}" other)"
pr_run 12 "${M1}" other full # main moves first, its tree tested as is
main_run 13 "${M1}" short success
C="$(merged "${M1}" code)" # C lands on the moved main: a tree no run tested
main_run 14 "${C}" full cancelled
branch_off notes "${C}" docs/notes.md '# Notes, more'
D="$(merged "${C}" notes)"
pr_run 15 "${D}" notes scan # D's fast lane, on exactly D's tree
if [ "$(code_of "${D}")" != "$(code_of "${C}")" ] || [ "$(code_of "${D}")" = "$(code_of "${M1}")" ]; then
  fail "the history of case 1 is wrong: D should carry C's code, which differs from the tested main's"
fi
decide "the 2026-11-17 gap: docs merge D on code merge C, whose tree no green full run tested" false "${D}"
if ! asked_for "verified-code-$(code_of "${D}")"; then
  fail "scripts/ci-verified-tree.sh should look for verified-code-$(code_of "${D}") (HEAD's code id), it asked for: $(tr '\n' ' ' <"${FAKE_DIR}/asked-names")"
fi

# ---- 2. The common case ----
# C's exact tree was checked in full by its own pull request run (main hadn't moved), C's main run was short, and D's
# fast lane scanned D's exact tree: D is short, and its summary names both runs. The history is built once; each call
# plays its runs into a fresh fake GitHub.
COMMON=""
common_case() {
  if [ -z "${COMMON}" ]; then
    new_history
    branch_off code "${B0}" Sources/app.swift 'let app = 2'
    C="$(merged "${B0}" code)"
    branch_off notes "${C}" docs/notes.md '# Notes, more'
    D="$(merged "${C}" notes)"
    COMMON="${REPO} ${C} ${D}"
  fi
  read -r REPO C D <<<"${COMMON}"
  FAKE_DIR="$(mktemp -d "${WORK}/fake.XXXXXX")"
  pr_run 21 "${C}" code full
  main_run 22 "${C}" short success
  pr_run 23 "${D}" notes scan
}
common_case
decide "the common case: D's fast lane scanned its tree, C's pull request run checked the same code in full" true "${D}"
if ! grep -q 'scanned by run 23 .* was verified by run 21 ' "${FAKE_DIR}/stderr"; then
  fail "a short docs-only merge should name the run that scanned its tree (23) and the full run of its code (21): $(tr '\n' ' ' <"${FAKE_DIR}/stderr")"
fi
common_case
decide "the common case, switched off (repository variable CI_VERIFIED_TREE)" false "${D}" VERIFIED_TREE_SWITCH=off
common_case
decide "the common case without D's own scan (no tree marker)" false "${D}" FAKE_FAIL_MATCH=verified-tree-

# The code marker's run (run 21), one fact at a time; D's own scan stays good.
code_run() { # <conclusion json> <event> <branch> [created] [status] [workflow] [repository] [head repository]
  run_record run-21.json "${6:-${GOOD_PATH}}" "$2" "${5:-completed}" "$1" "$(head_of code)" "${7:-o/r}" "${8:-o/r}" "${4:-${NOW}}" "$3"
}
edit_code_marker() { # <jq update of the artifact>
  local file
  file="${FAKE_DIR}/artifacts-verified-code-$(code_of "${D}").json"
  jq ".artifacts[0] |= ($1)" "${file}" >"${file}.next"
  mv "${file}.next" "${file}"
}
common_case; code_run '"failure"' pull_request code
decide "the code marker's run ended red (its last attempt)" false "${D}"
common_case; code_run '"cancelled"' pull_request code
decide "the code marker's run was cancelled" false "${D}"
common_case; code_run null pull_request code "${NOW}" in_progress
decide "the code marker's run is still running" false "${D}" VERIFIED_TREE_WAIT_SECONDS=0
common_case; code_run '"success"' pull_request code "${NOW}" completed .github/workflows/other.yml
decide "the code marker came from another workflow" false "${D}"
common_case; code_run '"success"' pull_request code "${NOW}" completed "${GOOD_PATH}" x/y
decide "the code marker's run belongs to another repository" false "${D}"
common_case; code_run '"success"' pull_request code "${NOW}" completed "${GOOD_PATH}" o/r x/y
decide "the code marker's run has its head in another repository" false "${D}"
common_case; edit_code_marker '.workflow_run.head_repository_id = 2'
decide "the code marker comes from a fork" false "${D}"
common_case; edit_code_marker '.workflow_run.head_sha = "0000000000000000000000000000000000000000"'
decide "the code marker names another head than its run" false "${D}"
common_case; edit_code_marker '.expired = true'
decide "the code marker expired" false "${D}"
common_case; code_run '"success"' pull_request code "${OLD}"
decide "a code marker 30 hours old counts (7 days, where a tree marker counts 24 hours)" true "${D}"
common_case; code_run '"success"' pull_request code "${WEEK_OLD}"
decide "a code marker older than 7 days" false "${D}"
common_case; code_run '"success"' push main
decide "a code marker from a full main run" true "${D}"
common_case; code_run '"success"' workflow_dispatch main
decide "a code marker from a full main run the slot dispatched" true "${D}"
common_case; code_run '"success"' workflow_dispatch merge-slot/pr-7
decide "a code marker from the slot's test of one pull request" true "${D}"
common_case; code_run '"success"' workflow_dispatch merge-slot/pr-7-draft
decide "a code marker from a dispatch on merge-slot/pr-7-draft (more after the number)" false "${D}"
common_case; code_run '"success"' workflow_dispatch merge-slot/pr-
decide "a code marker from a dispatch on merge-slot/pr- (no number)" false "${D}"
common_case; code_run '"success"' workflow_dispatch merge-slot/pr-batch
decide "a code marker from a batch's test run" false "${D}"
common_case; code_run '"success"' workflow_dispatch topic-7
decide "a code marker from a dispatch on another branch" false "${D}"
common_case; code_run '"success"' push topic
decide "a code marker from a push run off main" false "${D}"
common_case
decide "listing the code markers fails" false "${D}" FAKE_FAIL_MATCH=verified-code-
common_case; rm "${FAKE_DIR}/run-21.json"
decide "reading the code marker's run fails" false "${D}"

# ---- 3. A chain of docs merges: C, then D1, then D2 ----
chain() { # <yes|no>: C's own tree checked in full before it landed
  new_history
  branch_off code "${B0}" Sources/app.swift 'let app = 2'
  if [ "$1" = "yes" ]; then
    C="$(merged "${B0}" code)"
    pr_run 31 "${C}" code full
    main_run 32 "${C}" short success
  else
    pr_run 31 "$(merged "${B0}" code)" code full
    branch_off other "${B0}" Sources/lib.swift 'let lib = 1'
    M1="$(merged "${B0}" other)"
    pr_run 32 "${M1}" other full
    C="$(merged "${M1}" code)"
    main_run 33 "${C}" full cancelled
  fi
  branch_off notes "${C}" docs/notes.md '# Notes, more'
  D1="$(merged "${C}" notes)"
  pr_run 34 "${D1}" notes scan
  branch_off later "${D1}" docs/later.md '# Later'
  D2="$(merged "${D1}" later)"
  pr_run 36 "${D2}" later scan
}
chain yes; main_run 35 "${D1}" short success
decide "a chain: C checked in full, D1 short, then D2" true "${D2}"
chain no; main_run 35 "${D1}" full cancelled
decide "a chain on a C no green full run tested, D1's full main run cancelled by D2" false "${D2}"
chain no; main_run 35 "${D1}" full failure
decide "a chain on a C no green full run tested, D1's full main run red" false "${D2}"
chain no; main_run 35 "${D1}" full success
decide "a chain on an untested C whose code D1's full main run then checked: D2 is short" true "${D2}"

# ---- 4. Docs scanned on another tree ----
# D's pull request ran on the main before C landed, and no slot test ran: its marker names another tree.
new_history
branch_off notes "${B0}" docs/notes.md '# Notes, more'
pr_run 41 "$(merged "${B0}" notes)" notes scan
branch_off code "${B0}" Sources/app.swift 'let app = 2'
C="$(merged "${B0}" code)"
pr_run 42 "${C}" code full
main_run 43 "${C}" short success
D="$(merged "${C}" notes)"
decide "docs scanned on another tree: D's run tested its head on the main before C" false "${D}"
slot_test 44 "$(merged "${C}" notes)" scan
decide "the same, after the slot tested D's head on C (parents C and the head): short" true "${D}"
# Another docs merge landed between D's run and D: D's tree also holds its docs.
new_history
branch_off code "${B0}" Sources/app.swift 'let app = 2'
C="$(merged "${B0}" code)"
pr_run 45 "${C}" code full
main_run 46 "${C}" short success
branch_off notes "${C}" docs/notes.md '# Notes, more'
pr_run 47 "$(merged "${C}" notes)" notes scan
branch_off other-docs "${C}" docs/other.md '# Other'
D0="$(merged "${C}" other-docs)"
pr_run 48 "${D0}" other-docs scan
D="$(merged "${D0}" notes)"
decide "docs scanned on another tree: another docs merge landed between D's run and D" false "${D}"

# ---- 5. The other unverified ancestors ----
# A workflows pull request W merged by hand after main moved: its run tested W on the old main, so only main's full run
# of W could check W's code as it landed.
workflows_case() { # <conclusion of main's full run of W>
  new_history
  branch_off workflows "${B0}" .github/workflows/checks.yml 'name: checks'
  pr_run 51 "$(merged "${B0}" workflows)" workflows full
  branch_off code "${B0}" Sources/app.swift 'let app = 2'
  M1="$(merged "${B0}" code)"
  pr_run 52 "${M1}" code full
  main_run 53 "${M1}" short success
  W="$(merged "${M1}" workflows)"
  main_run 54 "${W}" full "$1"
  branch_off notes "${W}" docs/notes.md '# Notes, more'
  D="$(merged "${W}" notes)"
  pr_run 55 "${D}" notes scan
}
workflows_case cancelled
decide "after a workflows pull request merged by hand on a moved main, its main run cancelled" false "${D}"
workflows_case failure
decide "after a workflows pull request merged by hand on a moved main, its main run red" false "${D}"
workflows_case success
decide "after a workflows pull request merged by hand on a moved main, its full main run green: D is short" true "${D}"
# A batch: P1 and P2 tested together on merge-slot/pr-batch, then merged in order. Its run's code marker (as an older
# writer could leave) is refused, so only main's own full run after the batch can prove the code; when the batch stops
# after P1 (the rare path), main rests on a tree no run tested.
batch_case() { # <all|first> <conclusion of main's full run after the batch>
  local chain batch
  new_history
  branch_off p1 "${B0}" Sources/p1.swift 'let p1 = 1'
  branch_off p2 "${B0}" Sources/p2.swift 'let p2 = 1'
  chain="$(merged "$(merged "${B0}" p1)" p2)"
  batch="$(git -C "${REPO}" -c user.name=check -c user.email=check@example.invalid commit-tree "$(tree_of "${chain}")" \
    -p "${B0}" -p "$(head_of p1)" -p "$(head_of p2)" -m batch)"
  slot_test 56 "${batch}" batch-code merge-slot/pr-batch
  P1="$(merged "${B0}" p1)"
  MAIN_NOW="${P1}"
  if [ "$1" = "all" ]; then MAIN_NOW="$(merged "${P1}" p2)"; fi
  main_run 57 "${MAIN_NOW}" full "$2"
  branch_off notes "${MAIN_NOW}" docs/notes.md '# Notes, more'
  D="$(merged "${MAIN_NOW}" notes)"
  pr_run 58 "${D}" notes scan
}
batch_case all cancelled
decide "after a batch whose main run was cancelled: a batch's test run proves no code" false "${D}"
batch_case all failure
decide "after a batch whose main run was red" false "${D}"
batch_case first cancelled
decide "after a batch that stopped after its first member, main's run cancelled" false "${D}"
batch_case all success
decide "after a batch whose full main run passed: D is short" true "${D}"

# ---- 6. Code merges, as before: only their exact tree counts ----
new_history
branch_off code "${B0}" Sources/app.swift 'let app = 2'
C="$(merged "${B0}" code)"
pr_run 61 "${C}" code full
decide "a code merge whose exact tree its pull request run checked" true "${C}"
if asked_for "verified-code-$(code_of "${C}")"; then
  fail "scripts/ci-verified-tree.sh looked for a code marker for a code merge: only its exact tree may count"
fi
rm "${FAKE_DIR}/artifacts-verified-tree-$(tree_of "${C}").json"
decide "a code merge with a code marker for its code but no exact-tree marker" false "${C}"

# ---- 7. Paths git quotes, under either core.quotePath (2026-12-10) ----
# A merge that adds docs/中.md changes a path git quotes, which counts as code, so its exact tree alone is enough. Its
# run left only the tree marker here (say the code marker's upload failed): read as docs-only, it would run in full.
# The scripts pin core.quotePath=true; the person's own setting is played for one run only, never in a git config file.
new_history
branch_off quoted "${B0}" docs/中.md '# 中'
Q="$(merged "${B0}" quoted)"
pr_run 71 "${Q}" quoted scan
for quote in false true; do
  decide "a merge adding docs/中.md counts as code with core.quotePath=${quote}" true "${Q}" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.quotePath GIT_CONFIG_VALUE_0="${quote}"
done
