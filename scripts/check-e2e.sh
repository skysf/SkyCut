#!/usr/bin/env bash
# Drive a built SkyCut and its real MCP helper with synthetic media in CI's graphical session.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh

FFMPEG="${SRTFLOW_FFMPEG:-${PWD}/vendor/ffmpeg}"
if [ ! -x "${FFMPEG}" ]; then
  echo "End-to-end checks need an executable ffmpeg at ${FFMPEG}" >&2
  exit 1
fi

# These products are already built in CI. Build here too for check-local runs.
built="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${built}"; exit 1; }
swiftpm build --arch arm64 --product skycut-mcp
swiftpm build --arch arm64 --product skycut-web-motion
python3 -I -B checks/E2E/Harness.py
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
root="$(mktemp -d /tmp/skycut-e2e.XXXXXX)"

app="${root}/SkyCutE2E.app"
# The app runs with a fixture home inside the root (scripts/gui-smoke/e2e/launch.py): its data goes with the root, and nothing
# of it is in the login home's Library, so nothing there is deleted.
cleanup() {
  remove_test_app "${app}" ""
  rm -rf -- "${root}"
}
trap cleanup EXIT
test_app_exit_signals
mkdir -p "${app}/Contents/"{MacOS,Resources,Helpers}
cp "${BUILD_DIR}/SrtFlow" "${app}/Contents/MacOS/"
cp "${BUILD_DIR}/skycut-mcp" "${app}/Contents/Helpers/"
cp "${BUILD_DIR}/skycut-web-motion" "${app}/Contents/Helpers/"
resources="${BUILD_DIR}/SrtFlow_SrtFlow.bundle"
if [ -d "${resources}/Contents/Resources" ]; then
  ditto "${resources}/Contents/Resources" "${app}/Contents/Resources"
else
  ditto "${resources}" "${app}/Contents/Resources"
fi
ditto "${resources}" "${app}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${resources}" "${app}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
cp packaging/Info.plist "${app}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.srtflow.e2e$$.skystudiosmoke" "${app}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable SrtFlow" "${app}/Contents/Info.plist"
codesign --force --deep --sign - "${app}"

# The project focus step (set_view focus=true, scripts/gui-smoke/e2e/project_focus.py) takes the front and the keyboard:
# only on a GitHub-hosted runner, where nobody uses the Mac (as scripts/release-smoke/run.sh launches its App). Elsewhere the
# suite skips it and says so; there a missing report is red. The helper's Launch Services hand-off then goes through a
# wrapper that opens the staged App by its path: Launch Services never finds an app under /tmp by bundle id, registered or
# not (measured 2026-12-11), so nothing is registered. launch.py and project_focus.py check the same again.
if [ "${CI:-}" = true ] && [ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then
  export SRTFLOW_E2E_TAKE_FOCUS=1
else
  # Never inherited from a shell, and never on a local (act) or self-hosted Actions runner, which set CI and GITHUB_ACTIONS
  # too: there it would bring the test App to a developer's keyboard (Codex CXFOCUS1 finding 8, CXFOCUS1R2 finding 1).
  unset SRTFLOW_E2E_TAKE_FOCUS
fi
python3 -I -B scripts/gui-smoke/e2e/launch.py mcp "${app}" "${FFMPEG}" "$@" | tee "${root}/suite.log"
if [ "${SRTFLOW_E2E_TAKE_FOCUS:-}" = 1 ]; then
  grep -q '^MCP project focus: ' "${root}/suite.log" || { echo "The project focus step did not report" >&2; exit 1; }
fi
