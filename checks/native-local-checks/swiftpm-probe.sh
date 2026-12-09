#!/usr/bin/env bash
# Part of checks/native-local-checks.sh, which runs it with /bin/bash: scripts/swiftpm.sh's swiftpm against a fake swift
# first in PATH, under bash 3.2 with set -euo pipefail like every check script. It checks what swift receives (the
# subcommand, then --build-system native, then the caller's arguments unchanged, none at all included), that stdout holds
# only swift's stdout (the deprecation warning of Swift 6.4 stays on stderr, so a captured bin path is clean), that
# swift's status comes back, and that a caller's own --build-system or an unknown command is refused before swift runs.
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/swiftpm.sh

FAKE="$(mktemp -d)"
trap 'rm -rf "${FAKE}"' EXIT
# Records its arguments one per line, prints a bin path on stdout and a warning on stderr, exits with FAKE_STATUS.
cat >"${FAKE}/swift" <<'FAKE'
#!/bin/bash
printf '%s\n' "$@" >"${FAKE_ARGS}"
echo "/fake/.build/arm64-apple-macosx/debug"
echo "warning: '--build-system native' has been deprecated and will be removed in a future release" >&2
exit "${FAKE_STATUS:-0}"
FAKE
chmod +x "${FAKE}/swift"
export PATH="${FAKE}:${PATH}" FAKE_ARGS="${FAKE}/arguments" FAKE_STATUS=0
FAILED=0
fail() {
  echo "✗ swiftpm-probe: $*" >&2
  FAILED=1
}

# expect <what> <the arguments swift must get, joined by |> -- <swiftpm's arguments…>
expect() {
  local what="$1" want="$2" got out
  shift 3
  rm -f "${FAKE_ARGS}"
  if ! out="$(swiftpm "$@" 2>/dev/null)"; then
    fail "${what}: swiftpm failed"
    return 0
  fi
  got="$(paste -sd '|' "${FAKE_ARGS}")"
  [ "${got}" = "${want}" ] || fail "${what}: swift got「${got}」, expected「${want}」"
  [ "${out}" = "/fake/.build/arm64-apple-macosx/debug" ] || fail "${what}: stdout was「${out}」, not only swift's stdout"
}
expect "a bin path" "build|--build-system|native|--arch|arm64|--show-bin-path" -- build --arch arm64 --show-bin-path
expect "a run" "run|--build-system|native|--arch|arm64|SrtFlowCoreChecks" -- run --arch arm64 SrtFlowCoreChecks
expect "no argument after the command (set -u)" "test|--build-system|native" -- test
expect "a package command" "package|--build-system|native|describe" -- package describe
expect "an argument with a space stays one" "build|--build-system|native|-Xswiftc|-D X" -- build -Xswiftc "-D X"

# refused <what> <swiftpm's arguments…>: status 2, and swift never ran.
refused() {
  local what="$1" status=0
  shift
  rm -f "${FAKE_ARGS}"
  swiftpm "$@" >/dev/null 2>&1 || status=$?
  [ "${status}" = 2 ] || fail "${what}: status ${status}, expected 2"
  [ ! -e "${FAKE_ARGS}" ] || fail "${what}: swift ran anyway"
}
refused "another build system" build --build-system swiftbuild
refused "another build system after =" build --arch arm64 --build-system=xcode
refused "the flag the helper adds" run --build-system native X
refused "an unknown command" frobnicate --arch arm64
refused "no command at all"

# Through "$@", like expect and refused: the fake's output is noise (checks/no-swallowed-build-output.sh guards real builds).
quiet() { swiftpm "$@" >/dev/null 2>&1; }
stdout_only() { swiftpm "$@" 2>/dev/null; }
export FAKE_STATUS=3
status=0
quiet build --arch arm64 || status=$?
[ "${status}" = 3 ] || fail "swift exited 3, swiftpm returned ${status}"
if out="$(stdout_only build --arch arm64 --show-bin-path)"; then
  fail "a failing bin-path query looked like success (${out})"
fi
export FAKE_STATUS=0

if [ "${FAILED}" -ne 0 ]; then
  exit 1
fi
echo "✓ swiftpm-probe: 5 calls get --build-system native right after the command, stdout is swift's alone, 5 refusals, the status comes back"
