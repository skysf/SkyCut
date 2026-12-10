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
# only on CI's runner, where nobody uses the Mac. Elsewhere the suite skips it and says so; on CI a missing report is red.
# There the helper's Launch Services hand-off (open -b) is on, and open -b finds the staged App by its bundle id only once
# it is registered: registered here, unregistered and deleted by the exit trap (remove_test_app).
if [ "${CI:-}" = true ] && [ "${GITHUB_ACTIONS:-}" = true ]; then
  export SRTFLOW_E2E_TAKE_FOCUS=1
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${app}"
else
  # Never inherited from a shell: off CI's runner nothing may take the front (Codex CXFOCUS1 finding 8).
  unset SRTFLOW_E2E_TAKE_FOCUS
fi
python3 -I -B scripts/gui-smoke/e2e/launch.py mcp "${app}" "${FFMPEG}" "$@" | tee "${root}/suite.log"
if [ "${SRTFLOW_E2E_TAKE_FOCUS:-}" = 1 ]; then
  grep -q '^MCP project focus: ' "${root}/suite.log" || { echo "The project focus step did not report" >&2; exit 1; }
fi
