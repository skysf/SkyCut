#!/bin/bash
# Scan guard and self-test for the two rules in scripts/test-app-cleanup.sh
# (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md):
#  - every script that stages a test app unregisters and removes it at exit, after success or failure;
#  - rule 1, a run touches only its own things: every remove_test_app names the identity its run assigned;
#    test_app_cleanup_on_exit gets a bundle straight in the run's own `mktemp -d` root and the run's id; only the library reads
#    a bundle's plist (test_app_plist_id); only remove_test_app_folders and delete_test_defaults_now delete under a Library
#    folder (checks/test-app-cleanup/deletions.py and its self-test); only stop_test_app runs pkill, a pgrep pattern built from
#    a path goes through test_app_literal, a Swift pkill takes "--" and literalProcessPattern, and nothing runs killall;
#  - rule 2, a run owns its identity: every launcher that stages or starts an app takes a new id per run (test_app_run_id, or
#    the shell's pid in the id) or holds its fixed one (test_identity_hold);
#  - the helpers themselves: the exit hook's refusals, test_app_literal on odd paths, and the identity holds.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/test-app-cleanup.sh

failed=0
fail() {
  echo "✗ $*" >&2
  failed=1
}
listed() { # tracked and new files of scripts/ and checks/ with this suffix
  git ls-files --cached --others --exclude-standard scripts checks | { /usr/bin/grep -E "\\.($1)\$" || true; } | LC_ALL=C sort -u
}
code() { # matching lines of the given files, comment lines dropped (file:line: text)
  local pattern="$1"
  shift
  [ "$#" -gt 0 ] || return 0
  /usr/bin/grep -nE -- "${pattern}" "$@" /dev/null | { /usr/bin/grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' || true; }
}
shells="$(listed sh)"

# ---- Every staged bundle is unregistered and removed at exit ----
count=0
while IFS= read -r script; do
  case "${script}" in
    scripts/build-app.sh|scripts/build-beta-app.sh|scripts/build-dmg.sh) continue ;; # Release artifacts.
  esac
  /usr/bin/grep -Eq '^[[:space:]]*mkdir[[:space:]].*/Contents(/|")' "${script}" || continue
  count=$((count + 1))
  if /usr/bin/grep -Eq '^[[:space:]]*(source|\.) .*test-app-cleanup\.sh' "${script}" &&
     { /usr/bin/grep -Eq '^[[:space:]]*test_app_cleanup_on_exit ' "${script}" ||
       { /usr/bin/grep -Eq '^[[:space:]]*trap .* EXIT' "${script}" && /usr/bin/grep -Eq 'remove_test_app ' "${script}"; }; }; then
    continue
  fi
  fail "${script} stages a test app without an unregister-and-remove exit trap"
done <<< "${shells}"
if [ "${count}" -eq 0 ] || ! /usr/bin/grep -Fq '"${register}" -u "$1"' scripts/test-app-cleanup.sh; then
  fail 'Test app inventory is empty or the cleanup does not call lsregister -u'
fi

scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT
export TEST_DEFAULTS_HOME="${scratch}/home" # every deletion below happens in this fake home, never the login one
unset SRTFLOW_TEST_DEFAULTS_LIST # and none of this self-test's ids reaches an entry point's list (deleted in the real home)
mkdir -p "${TEST_DEFAULTS_HOME}/Library/Preferences"
for expected in 0 37; do
  stage="${scratch}/case ${expected}"
  bundle="${stage}/Fixture.app"
  status=0
  (
    sleep() { :; }
    unregister_test_app() {
      [ -d "$1" ] && printf '%s\n' "$1" > "${scratch}/unregistered-${expected}"
    }
    test_app_cleanup_on_exit "${bundle}" "${stage}" com.srtflow.SrtFlow.trapcheck.run4242
    mkdir -p "${bundle}"
    exit "${expected}"
  ) || status=$?
  if [ "${status}" -ne "${expected}" ] || [ -e "${stage}" ] ||
     [ "$(cat "${scratch}/unregistered-${expected}" 2>/dev/null || true)" != "${bundle}" ]; then
    fail "Test app trap failed to unregister before removal or changed exit ${expected}"
  fi
done

# The synthetic App can be removed even if detaching its read-only DMG fails.
stage="${scratch}/dmg"
mkdir -p "${stage}/fixture/SkyCut.app"
status=0
/bin/bash -e -c '
  . scripts/test-app-cleanup.sh
  WORK="$1"
  FIXTURE_APP="${WORK}/fixture/SkyCut.app"
  MOUNT="${WORK}/mount"
  MOUNTED=1
  unregister_test_app() { :; }
  hdiutil() { return 37; }
  eval "$2"
  cleanup
' -- "${stage}" "$(sed -n '/^cleanup() {$/,/^}$/p' scripts/check-dmg.sh)" || status=$?
if [ "${status}" -ne 37 ] || [ -e "${stage}/fixture/SkyCut.app" ]; then
  fail 'The DMG test left its fixture app when detach failed'
fi

# ---- Rule 1: whose data a run deletes ----
# shellcheck disable=SC2086 # one file per word
calls="$(code '^[[:space:]]*remove_test_app ' ${shells} | { /usr/bin/grep -v '^scripts/test-app-cleanup\.sh:' || true; })"
named='remove_test_app[[:space:]]+("[^"]*"|[^[:space:]"]+)[[:space:]]+("[^"]*"|[^[:space:]"#]+)'
unnamed="$(printf '%s\n' "${calls}" | { /usr/bin/grep -vE "${named}" || true; } | sed '/^$/d')"
[ -z "${unnamed}" ] || fail "remove_test_app must name the identity its run assigned (\"\" when it keeps nothing in the login home):
${unnamed}"
# The exit hook: the bundle straight in the run's fresh mktemp root, and the id the run assigned with test_app_run_id.
fresh_root='="\$\(mktemp -d[^)]*\)"$'
# shellcheck disable=SC2086
while IFS= read -r hit; do
  [ -n "${hit}" ] || continue
  file="${hit%%:*}"
  case "${file}" in checks/test-app-cleanup.sh|checks/test-defaults-cleanup.sh) continue ;; esac # these self-tests
  word='"\$\{?([A-Za-z_]+)\}?"'
  triple="$(printf '%s\n' "${hit}" | sed -nE "s/.*test_app_cleanup_on_exit ${word} ${word} ${word}.*/\\1 \\2 \\3/p")"
  read -r bundle root id <<< "${triple:-- - -}"
  if [ -z "${triple}" ] || ! /usr/bin/grep -Eq "^[[:space:]]*${root}${fresh_root}" "${file}" ||
     ! /usr/bin/grep -Eq "^[[:space:]]*${bundle}=\"\\\$\{?${root}\}?/[^/\"]+\.app\"$" "${file}" ||
     ! /usr/bin/grep -Eq "^[[:space:]]*${id}=\"\\\$\(test_app_run_id [^)]+\)\"$" "${file}"; then
    fail "${file}: test_app_cleanup_on_exit takes a bundle built in the run's own \"\$(mktemp -d)\" root and the id from \
test_app_run_id: ${hit#*:}"
  fi
done <<< "$(code '^[[:space:]]*test_app_cleanup_on_exit ' ${shells})"
deletions="$(python3 -I checks/test-app-cleanup/deletions.py)"
[ -z "${deletions}" ] || fail "only remove_test_app_folders and delete_test_defaults_now delete under a Library folder:
${deletions}"
python3 -I checks/test-app-cleanup/deletions.py --self-test \
  || fail 'the deletion scan no longer tells a launcher, another function of the shared script and the allowed one apart'
# shellcheck disable=SC2086
plist="$(code 'test_app_plist_id' ${shells} $(listed py) | { /usr/bin/grep -vE '^(scripts|checks)/test-app-cleanup\.sh:' || true; })"
[ -z "${plist}" ] || fail "only scripts/test-app-cleanup.sh reads a bundle's plist id (the run's assigned id decides, never a plist):
${plist}"

# ---- Rule 1: a folder or file named by input is a new one the run claims, or a folder these scripts made ----
claims="$(printf '%s\n' \
  'scripts/check-playback-start.sh|test_claim_folder "${out}" || exit 2' \
  'scripts/check-preview-perf.sh|test_claim_folder "${OUT_DIR}" || exit 2' \
  'scripts/gui-smoke/in-process/copy-project.sh|test_claim_folder "$DST" || exit 2' \
  'scripts/gui-smoke/client-measure/make_fixture.sh|test_claim_folder "$F" || exit 2' \
  'scripts/gui-smoke/in-process/run.sh|! test_folder_made "$(dirname "${PROJECT}")"' \
  'scripts/gui-smoke/in-process/run.sh|OUT_DIR="$(mktemp -d "$(dirname "${SCRIPT}")/${STEPS}.run.XXXXXX")"' \
  'scripts/gui-smoke/run-logged.sh|set -C' \
  'scripts/gui-smoke/mcp-client/client.py|test_claim_folder' \
  'scripts/gui-smoke/client-measure/run_claude.py|"test_claim_folder"' \
  'scripts/gui-smoke/client-measure/run_claude.py|.fixture-complete' \
  'scripts/gui-smoke/client-measure/report.py|open(path, "x")' \
  'scripts/gui-smoke/sky-studio/smoke_session.py|test_folder_made' \
  'checks/Listening/Dump.swift|createDirectory(at: directory, withIntermediateDirectories: false)' \
  'checks/Listening/Dump.swift|guard !directory.pathComponents.contains(where: { $0 == "."' \
  'checks/RegionFraming/Main.swift|createDirectory(at: evidence, withIntermediateDirectories: false)' \
  'checks/RegionFraming/Main.swift|guard !evidence.pathComponents.contains(where: { $0 == "."')"
for script in scripts/render-*.sh; do claims="${claims}
${script}|test_claim_folder \"\${OUT_DIR}\" || exit 2"; done
while IFS='|' read -r file text; do
  /usr/bin/grep -Fq -- "${text}" "${file}" || fail "${file} no longer claims what it writes into (${text}): rule 1"
done <<< "${claims}"
# The Sky Studio drivers take their folder only through smoke_session.folder (a session folder run.sh made).
# shellcheck disable=SC2086
drivers="$(code 'environ\.get\(["'"'"']SKYSTUDIO_SMOKE_DIR["'"'"'], ' $(listed py) \
  | { /usr/bin/grep -v '^scripts/gui-smoke/sky-studio/smoke_session\.py:' || true; })"
[ -z "${drivers}" ] || fail "a smoke driver reads SKYSTUDIO_SMOKE_DIR itself; take smoke_session.folder() (a session folder run.sh made):
${drivers}"
# Their helper talks only to the session's app: its environment is smoke_session.mcp_env(), which drops inherited SRTFLOW_MCP_*,
# and the app's identity comes from smoke_session.bundle(), never a fixed one.
helpers="$(code 'MCP\(' scripts/gui-smoke/sky-studio/*.py | { /usr/bin/grep -vF 'env=smoke_session.mcp_env())' || true; })"
[ -z "${helpers}" ] || fail "a Sky Studio driver starts its helper with another environment than smoke_session.mcp_env() (an inherited \
SRTFLOW_MCP_SOCKET would reach another app, the user's SkyCut included):
${helpers}"
fixed="$(code 'skystudiosmoke' scripts/gui-smoke/sky-studio/*.py \
  | { /usr/bin/grep -v '^scripts/gui-smoke/sky-studio/smoke_session\.py:' || true; })"
[ -z "${fixed}" ] || fail "a Sky Studio driver names a fixed identity; take smoke_session.bundle():
${fixed}"
# The in-process smoke's open and projectWindow steps open only a copy-project.sh copy; a snapshot's name is a plain file name.
driver=Sources/SrtFlow/SmokeDriver.swift
if [ "$(/usr/bin/grep -cF 'let copy = try madeCopy(file)' "${driver}")" != 2 ] || ! /usr/bin/grep -Fq '".skycut-test-session"' "${driver}" ||
   ! /usr/bin/grep -Fq '!name.contains("/"), !name.contains("..")' "${driver}"; then
  fail "${driver}: the open and projectWindow steps go through madeCopy (a copy-project.sh copy), and a snapshot name is a plain one"
fi

# ---- Rule 1: what a run stops (this file's own fakes and messages aside) ----
# shellcheck disable=SC2086
kills="$(code '(^|[^A-Za-z_-])pkill([^A-Za-z_-]|$)' ${shells} \
  | { /usr/bin/grep -vE '^(scripts|checks)/test-app-cleanup\.sh:' || true; })"
[ -z "${kills}" ] || fail "only stop_test_app (scripts/test-app-cleanup.sh) runs pkill:
${kills}"
# shellcheck disable=SC2086
patterns="$(code '(^|[^A-Za-z_-])pgrep[^|;&]*[[:space:]]-[A-Za-z]*f' ${shells} | { /usr/bin/grep -v 'test_app_literal' || true; } \
  | { /usr/bin/grep -vE '^(scripts|checks)/test-app-cleanup\.sh:' || true; })"
[ -z "${patterns}" ] || fail "a pgrep -f pattern built from a path goes through test_app_literal (a folder name is not a pattern):
${patterns}"
# shellcheck disable=SC2086
everyone="$(code 'killall' ${shells} $(listed 'py|swift') | { /usr/bin/grep -v '^checks/test-app-cleanup\.sh:' || true; })"
[ -z "${everyone}" ] || fail "nothing runs killall (it stops by name, the user's apps included):
${everyone}"
# shellcheck disable=SC2086
python_kills="$(code '["'"'"'](/usr/bin/)?(pkill|pgrep)["'"'"']' $(listed py) \
  | { /usr/bin/grep -vE '^checks/MCP/(SmokeClientChecks|SmokeLauncherCases)\.py:' || true; })" # their fakes
[ -z "${python_kills}" ] || fail "a Python script runs pkill or pgrep (stop by a pid it recorded, or through stop_test_app):
${python_kills}"
swift_kills=""
# shellcheck disable=SC2086
for file in $(code 'pkill|pgrep' $(listed swift) | cut -d: -f1 | LC_ALL=C sort -u); do
  swift_kills="${swift_kills}$(code '"-[A-Za-z0-9]*f"' "${file}" | { /usr/bin/grep -v '"--", literalProcessPattern(' || true; })"
done
[ -z "${swift_kills}" ] || fail "a Swift pkill / pgrep pattern takes \"--\" and literalProcessPattern(path):
${swift_kills}"

# ---- Rule 2: a new identity per run, or the fixed one held ----
staged=0
while IFS= read -r script; do
  case "${script}" in
    scripts/build-app.sh|scripts/build-beta-app.sh|scripts/build-dmg.sh) continue ;; # the real apps, never started here
    scripts/check-dmg.sh) continue ;; # a fixture folder with no plist, never started
    checks/test-app-cleanup.sh|checks/test-defaults-cleanup.sh) continue ;; # these self-tests
  esac
  /usr/bin/grep -Eq '^[[:space:]]*mkdir[[:space:]].*/Contents(/|")' "${script}" || continue
  # The id a plist heredoc gives (on the key's line or the next) or PlistBuddy sets.
  ids="$(awk '
    /CFBundleIdentifier<\/key>/ { line = $0; if (line !~ /<string>/) getline line
      if (match(line, /<string>[^<]+<\/string>/)) print substr(line, RSTART + 8, RLENGTH - 17) }
    /Set :CFBundleIdentifier / { if (match($0, /Set :CFBundleIdentifier [^"]+/)) print substr($0, RSTART + 24, RLENGTH - 24) }
  ' "${script}")"
  if [ -z "${ids}" ]; then
    fail "${script} stages an app whose bundle id this scan cannot read"
    continue
  fi
  for id in ${ids}; do
    staged=$((staged + 1))
    case "${id}" in *'$$'*) continue ;; esac # the shell's pid in the id: a new one per run
    var="$(printf '%s' "${id}" | sed -n -E 's/^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$/\1/p')"
    if [ -n "${var}" ] && /usr/bin/grep -Eq "^[[:space:]]*${var}=\"\\\$\(test_app_run_id [^)]+\)\"$" "${script}"; then continue; fi
    if [ -n "${var}" ] && /usr/bin/grep -Eq "test_identity_hold \"\\\$\{?${var}\}?\"" "${script}"; then continue; fi
    fail "${script} gives its app the fixed id ${id}: two runs at once would share its data. Take test_app_run_id, or hold \
it with test_identity_hold when other processes need it."
  done
done <<< "${shells}"
[ "${staged}" -gt 0 ] || fail 'no staged app found: the identity scan is broken'

# ---- The helpers ----
# The exit hook refuses these. rm and remove_test_app are stubbed in each try, so even a wrong accept deletes nothing.
refuse() {
  if ( rm() { :; }; remove_test_app() { :; }; test_app_cleanup_on_exit "$@" ) 2>/dev/null; then
    fail "test_app_cleanup_on_exit took '$1' in '$2' as '${3:-}'"
  fi
}
run_id=com.srtflow.SrtFlow.x.run1
refuse "${scratch}/elsewhere/Fixture.app" "${scratch}/root" "${run_id}"
refuse /Applications/SkyCut.app "" "${run_id}"
refuse /Fixture.app / "${run_id}"
refuse "${scratch}/root/../elsewhere/Fixture.app" "${scratch}/root" "${run_id}"
refuse "${scratch}/root/nested/Fixture.app" "${scratch}/root" "${run_id}"
refuse "${scratch}/root/.." "${scratch}/root" "${run_id}"
refuse "${scratch}/root/Fixture.app" "${scratch}/root" com.srtflow.SrtFlow
refuse "${scratch}/root/Fixture.app" "${scratch}/root" ""
odd='/tmp/a|.|b.c/(x)[y]{z}^$*+?\w'
literal="$(test_app_literal "${odd}")"
if ! /usr/bin/grep -Eq -- "${literal}" <<< "/private${odd}/SrtFlowDev" ||
   /usr/bin/grep -Eq -- "${literal}" <<< $'/tmp/aXb.c\n/Applications/SkyCut.app/Contents/MacOS/SkyCut' ||
   /usr/bin/grep -Eq -- "$(test_app_literal 'x|.|y')" <<< '/Applications/SkyCut.app/Contents/MacOS/SkyCut'; then
  fail 'test_app_literal does not match a path as plain text'
fi
(
  pkill() { echo "pkill $*" >> "${scratch}/pkills"; }
  stop_test_app ""
) || fail 'stop_test_app failed on an empty path'
[ ! -e "${scratch}/pkills" ] || fail "stop_test_app with an empty path ran: $(cat "${scratch}/pkills")"
# test_lock takes over a lock whose process is gone, and one left half made 5 s ago; never one whose process runs.
locks="${scratch}/locks"
mkdir -p "${locks}/gone" "${locks}/live" "${locks}/half"
( : ) & gone_pid="$!"
wait "${gone_pid}"
echo "${gone_pid}" > "${locks}/gone/pid"
echo "$$" > "${locks}/live/pid"
touch -t 202601010000 "${locks}/half"
(test_lock "${locks}/gone" 0) || fail 'a lock whose process is gone is not taken over'
if (test_lock "${locks}/live" 0); then fail 'a lock whose process runs was taken'; fi
(test_lock "${locks}/half" 0) || fail 'a lock left half made is not taken over'
# The holds live in macOS's per-user temporary folder, never a caller's TMPDIR: two terminals must see each other's holds.
holds_body="$(sed -n '/^test_identity_holds() {$/,/^}$/p' scripts/test-app-cleanup.sh)"
if ! /usr/bin/grep -Fq 'getconf DARWIN_USER_TEMP_DIR' <<< "${holds_body}" || /usr/bin/grep -Fq 'TMPDIR' <<< "${holds_body}"; then
  fail 'test_identity_holds must take the per-user temporary folder (getconf DARWIN_USER_TEMP_DIR), never TMPDIR'
fi
# The identity holds, in a scratch holds folder, with the running apps stubbed.
holds_dir="${scratch}/holds" # not "holds": the library's functions have a local of that name, and bash scopes dynamically
mkdir -p "${holds_dir}"
(
  failed=0
  test_identity_holds() { printf '%s' "${holds_dir}"; }
  apps=""
  test_identity_app_runs() { case " ${apps} " in *" $1 "*) return 0 ;; esac; return 1; }
  id=com.srtflow.SrtFlow.held.skystudiosmoke
  result() { if "$@" 2>/dev/null; then echo 0; else echo $?; fi; }
  [ "$(result test_identity_hold "${id}" S1 /tmp/s1)" = 0 ] || fail 'a free identity is not taken'
  [ "$(result test_identity_hold "${id}" S1)" = 0 ] || fail 'the run that holds an identity is refused it again'
  [ "$(result test_identity_hold "${id}" S2)" = 2 ] || fail 'another run took an identity whose holder still runs'
  [ "$(result test_identity_mine "${id}" S2)" = 2 ] || fail "another run may delete an identity's data while its holder runs"
  test_identity_release "${id}" S2
  test_identity_held_by "${id}" S1 || fail 'a run that does not hold an identity released it'
  echo 99999 > "${holds_dir}/${id}/pid"
  apps="${id}"
  [ "$(result test_identity_hold "${id}" S2)" = 2 ] || fail 'another run took an identity whose app still runs'
  apps=""
  [ "$(result test_identity_hold "${id}" S2)" = 0 ] || fail 'a hold left by a run that is gone is not taken over'
  test_identity_release "${id}" S2
  [ ! -e "${holds_dir}/${id}" ] || fail 'the holder does not release its identity'
  apps="${id}"
  [ "$(result test_identity_hold "${id}" S3)" = 2 ] || fail 'an identity no run holds is taken while an app with it runs'
  [ "$(result test_identity_hold com.srtflow.SrtFlow S3)" = 1 ] || fail "the release's id can be held"
  [ ! -e "${holds_dir}/.mutex" ] || fail 'the holds mutex is left behind'
  [ "${failed}" -eq 0 ]
) || fail 'the identity holds do not take, refuse, take over and release as rule 2 says'

[ "${failed}" -eq 0 ] || exit 1
echo "✓ ${count} test app staging scripts use cleanup; ${staged} staged apps take a run's own id or hold theirs; deletions, \
plist reads and stops only through scripts/test-app-cleanup.sh; its helpers refuse what they must."
