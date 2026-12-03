#!/bin/bash
# Find check and smoke scripts that stage bundles and verify that failure still unregisters and removes them. And who decides
# what goes (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md):
#  - every remove_test_app call names the identity its run assigned; only test_app_cleanup_on_exit lets a plist decide, for a
#    bundle built in the run's own `mktemp -d` root;
#  - only scripts/test-app-cleanup.sh deletes anything under ~/Library/Application Support, Caches or Saved Application State
#    (checks/TestAppDeletions.py scans scripts/ and checks/);
#  - a pkill or pgrep pattern built from a path goes through test_app_literal (a folder name is not a pattern).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/test-app-cleanup.sh

failed=0
count=0
while IFS= read -r script; do
  case "${script}" in
    scripts/build-app.sh|scripts/build-beta-app.sh|scripts/build-dmg.sh) continue ;; # Release artifacts.
  esac
  /usr/bin/grep -Eq '^[[:space:]]*mkdir[[:space:]].*/Contents(/|")' "${script}" || continue
  count=$((count + 1))
  if /usr/bin/grep -Eq '^[[:space:]]*(source|\.) .*test-app-cleanup\.sh' "${script}" &&
     { /usr/bin/grep -Eq '^[[:space:]]*test_app_cleanup_on_exit ' "${script}" ||
       { /usr/bin/grep -Eq '^[[:space:]]*trap .* EXIT' "${script}" &&
         /usr/bin/grep -Eq '^[[:space:]]*remove_test_app ' "${script}"; }; }; then
    continue
  fi
  echo "✗ ${script} stages a test app without an unregister-and-remove exit trap" >&2
  failed=1
done < <(find scripts checks -name '*.sh' -type f | sort)
if [ "${count}" -eq 0 ] || ! /usr/bin/grep -Fq '"${register}" -u "$1"' scripts/test-app-cleanup.sh; then
  echo '✗ Test app inventory is empty or the cleanup does not call lsregister -u' >&2
  failed=1
fi

scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT
for expected in 0 37; do
  stage="${scratch}/case ${expected}"
  bundle="${stage}/Fixture.app"
  status=0
  (
    unregister_test_app() {
      [ -d "$1" ] && printf '%s\n' "$1" > "${scratch}/unregistered-${expected}"
    }
    test_app_cleanup_on_exit "${bundle}" "${stage}"
    mkdir -p "${bundle}"
    exit "${expected}"
  ) || status=$?
  if [ "${status}" -ne "${expected}" ] || [ -e "${stage}" ] ||
     [ "$(cat "${scratch}/unregistered-${expected}" 2>/dev/null || true)" != "${bundle}" ]; then
    echo "✗ Test app trap failed to unregister before removal or changed exit ${expected}" >&2
    failed=1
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
  echo '✗ The DMG test left its fixture app when detach failed' >&2
  failed=1
fi

# ---- Whose data a run deletes, and what a stop matches ----
calls="$(/usr/bin/grep -rnE '^[[:space:]]*remove_test_app ' scripts checks --include='*.sh' \
  | { /usr/bin/grep -v '^scripts/test-app-cleanup\.sh:' || true; })"
named='remove_test_app[[:space:]]+("[^"]*"|[^[:space:]"]+)[[:space:]]+("[^"]*"|[^[:space:]"#]+)'
unnamed="$(printf '%s\n' "${calls}" | { /usr/bin/grep -vE "${named}" || true; } | sed '/^$/d')"
if [ -n "${unnamed}" ]; then
  echo '✗ remove_test_app must name the identity its run assigned ("" when the app keeps nothing in the login home):' >&2
  printf '%s\n' "${unnamed}" | sed 's/^/    /' >&2
  failed=1
fi
# test_app_cleanup_on_exit lets the bundle's plist decide whose data goes: only for a bundle built in a fresh mktemp root.
fresh_root='="\$\(mktemp -d[^)]*\)"$'
while IFS= read -r hit; do
  [ -n "${hit}" ] || continue
  file="${hit%%:*}"
  case "${file}" in checks/test-app-cleanup.sh|checks/test-defaults-cleanup.sh) continue ;; esac # the helpers' own tests
  pair="$(printf '%s\n' "${hit}" | sed -nE 's/.*test_app_cleanup_on_exit "\$\{?([A-Za-z_]+)\}?" "\$\{?([A-Za-z_]+)\}?".*/\1 \2/p')"
  bundle="${pair% *}"
  root="${pair#* }"
  if [ -z "${pair}" ] || ! /usr/bin/grep -Eq "^[[:space:]]*${root}${fresh_root}" "${file}" ||
     ! /usr/bin/grep -Eq "^[[:space:]]*${bundle}=\"\\\$\{?${root}\}?/[^/\"]+\.app\"$" "${file}"; then
    echo "✗ ${file}: test_app_cleanup_on_exit needs the bundle built in the run's own \"\$(mktemp -d)\" root: ${hit#*:}" >&2
    failed=1
  fi
done <<< "$(/usr/bin/grep -rnE '^[[:space:]]*test_app_cleanup_on_exit ' scripts checks --include='*.sh' || true)"
deletions="$(python3 -I checks/test-app-cleanup/deletions.py)"
if [ -n "${deletions}" ]; then
  echo '✗ only remove_test_app_folders (scripts/test-app-cleanup.sh) deletes under Library/Application Support, Caches or Saved Application State:' >&2
  printf '%s\n' "${deletions}" | sed 's/^/    /' >&2
  failed=1
fi
patterns="$(/usr/bin/grep -rnE '(pkill|pgrep)[^|;&]* -f ' scripts checks --include='*.sh' | { /usr/bin/grep -F '$' || true; } \
  | { /usr/bin/grep -v 'test_app_literal' || true; } | { /usr/bin/grep -v '^scripts/test-app-cleanup\.sh:' || true; })"
if [ -n "${patterns}" ]; then
  echo '✗ a pkill / pgrep pattern built from a path goes through test_app_literal or stop_test_app (a folder name is not a pattern):' >&2
  printf '%s\n' "${patterns}" | sed 's/^/    /' >&2
  failed=1
fi
# The helpers themselves: a bundle outside its root is refused; a path matches as plain text only.
if (test_app_cleanup_on_exit "${scratch}/elsewhere/Fixture.app" "${scratch}/root") 2>/dev/null; then
  echo '✗ test_app_cleanup_on_exit took a bundle outside the run'"'"'s root' >&2
  failed=1
fi
odd='/tmp/a|b.c/(x)[y]{z}^$*+?\w'
literal="$(test_app_literal "${odd}")"
if ! printf '%s\n' "/private${odd}/SrtFlowDev" | /usr/bin/grep -Eq -- "${literal}" ||
   printf '%s\n' '/tmp/aXb.c' '/Applications/SkyCut.app/Contents/MacOS/SkyCut' | /usr/bin/grep -Eq -- "${literal}" ||
   printf '%s\n' '/Applications/SkyCut.app/Contents/MacOS/SkyCut' | /usr/bin/grep -Eq -- "$(test_app_literal 'x|')"; then
  echo '✗ test_app_literal does not match a path as plain text' >&2
  failed=1
fi

[ "${failed}" -eq 0 ] || exit 1
echo "✓ ${count} test app staging scripts use cleanup. The trap preserves both success and failure; each run names whose data goes, only the cleanup deletes data folders, stops match paths as text."
