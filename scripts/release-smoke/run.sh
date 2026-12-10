#!/bin/bash
# Smokes a release DMG on the oldest macOS SkyCut supports, before its update feed goes live: the download and its
# SHA-256, the DMG's and the App's notarization and signatures, the version, then the App launched from a scratch folder
# (alive with a window after 45 s), its MCP helper's handshake, and no crash, hang or spin report from SkyCut or its
# helpers. .github/workflows/release-smoke.yml runs it on a GitHub-hosted macos-15 runner; the release steps
# (docs/build/build-and-packaging.md, "Smoke on the oldest supported macOS") say when.
#
# - It fetches like the update client (Sources/SrtFlow/AppUpdate/AppUpdateHTTP.swift): no redirect followed, HTTP 200 only.
# - Nothing of the package runs unless its tickets, signatures and Gatekeeper's verdicts all pass: a failed check stops
#   the run before the DMG is mounted (the DMG's) or before the first dlopen, helper or launch (the App's).
# - Once code of the bundle has run, every exit collects SkyCut's and its helpers' crash, hang and spin reports after one
#   bounded wait for late ones: any report fails the run and goes into the artifact.
#
# Usage:
#   scripts/release-smoke/run.sh --url https://downloads.skylu.ai/skycut/<file>.dmg --sha256 <64 hex> --version <x.y.z>
#   scripts/release-smoke/run.sh --feed       # the DMG https://skylu.ai/updates/skycut.json names (pull requests)
#   add --no-launch to stop before the launch (any Mac). Without it the launch needs a GitHub-hosted runner: the release
#   App is the real SkyCut (bundle id, data folder, preferences, keychain), so on a person's Mac it would use their data.
# The screenshot and any crash reports go to $SMOKE_OUT (default: a folder it prints). Runs under /bin/bash 3.2.
set -euo pipefail
cd "$(dirname "$0")/../.."
HERE=scripts/release-smoke
FEED_URL=https://skylu.ai/updates/skycut.json
REPORT_WAIT=30 # seconds the exit waits for late crash reports (ReportCrash writes one a few seconds after a crash)
URL="" SHA="" VERSION="" FEED=0 LAUNCH=1
while [ $# -gt 0 ]; do
  case "$1" in
    --url) URL="${2:-}"; shift 2 ;;
    --sha256) SHA="${2:-}"; shift 2 ;;
    --version) VERSION="${2:-}"; shift 2 ;;
    --feed) FEED=1; shift ;;
    --no-launch) LAUNCH=0; shift ;;
    *) echo "✗ unknown argument: $1 (usage at the top of $0)" >&2; exit 2 ;;
  esac
done
if [ "${LAUNCH}" = 1 ] && { [ "${GITHUB_ACTIONS:-}" != true ] || [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]; }; then
  echo "✗ launching the release App needs a GitHub-hosted runner (it would run on this Mac's SkyCut data); add --no-launch" >&2
  exit 2
fi

WORK="$(mktemp -d)"
OUT="${SMOKE_OUT:-${WORK}/out}"
MOUNT="${WORK}/mount"
APP="${WORK}/app/SkyCut.app"
MARKER="${WORK}/started" # made right before the bundle's code first runs; reports newer than it count
mkdir -p "${OUT}/reports" "${MOUNT}" "${WORK}/app"
MOUNTED=0
PID=""
SYSTEM="$(sw_vers -productVersion)"
REGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
REPORT_DIRS="${HOME}/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports"
# The job summary ($GITHUB_STEP_SUMMARY on the runner): every note and every ✗, written at exit, whatever ended the run.
SUMMARY=""
note() {
  echo "  $*"
  SUMMARY="${SUMMARY}- $*
"
}
FAILED=0
fail() {
  echo "✗ $*" >&2
  SUMMARY="${SUMMARY}- ✗ $*
"
  FAILED=1
}
die() {
  fail "$@"
  exit 1
}
reports() { # SkyCut's and its helpers' reports since the marker, one path per line, each copied to $OUT/reports
  local dir report
  for dir in ${REPORT_DIRS}; do
    [ -d "${dir}" ] || continue
    find "${dir}" -maxdepth 2 -type f -newer "${MARKER}" \
      \( -name 'SkyCut*' -o -name 'skycut-mcp*' -o -name 'skycut-web-motion*' -o -name 'ffmpeg*' \) \
      \( -name '*.ips' -o -name '*.crash' -o -name '*.hang' -o -name '*.spin' \) 2>/dev/null > "${WORK}/reports.txt" || true
    while IFS= read -r report; do
      [ -n "${report}" ] || continue
      cp "${report}" "${OUT}/reports/" 2>/dev/null || true
      echo "${report}"
    done < "${WORK}/reports.txt"
  done
}
# One bounded poll: up to REPORT_WAIT s, done early once reports are there and the list held still for a round.
poll_reports() {
  local waited=0 found="" previous=""
  while :; do
    found="$(reports)"
    if [ -n "${found}" ] && [ "${found}" = "${previous}" ]; then break; fi
    [ "${waited}" -lt "${REPORT_WAIT}" ] || break
    previous="${found}"
    sleep 3
    waited=$((waited + 3))
  done
  printf '%s\n' "${found}"
}
cleanup() {
  local status=$? found
  if [ -n "${PID}" ] && kill -0 "${PID}" 2>/dev/null; then kill -KILL "${PID}" 2>/dev/null || true; fi
  PID=""
  if [ "${MOUNTED}" = 1 ]; then hdiutil detach "${MOUNT}" -force -quiet && MOUNTED=0 || true; fi
  if [ -f "${MARKER}" ]; then
    echo "==> crash, hang and spin reports since the bundle's code first ran (up to ${REPORT_WAIT} s for late ones)"
    found="$(poll_reports)"
    if [ -n "${found}" ]; then
      fail "crash, hang or spin reports (in the artifact):
${found}"
    else
      note "no crash, hang or spin report from SkyCut, skycut-mcp, skycut-web-motion or ffmpeg"
    fi
  fi
  if [ "${FAILED}" != 0 ] && [ "${status}" = 0 ]; then status=1; fi
  if [ -d "${APP}" ]; then "${REGISTER}" -u "${APP}" >/dev/null 2>&1 || true; fi
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### Release smoke: SkyCut ${VERSION:-?} on macOS ${SYSTEM}: $([ "${status}" = 0 ] && echo passed || echo FAILED)"
      echo
      printf '%s' "${SUMMARY}"
    } >> "${GITHUB_STEP_SUMMARY}" || true
  fi
  echo "  results: ${OUT}"
  if [ "${status}" != 0 ]; then
    echo "✗ release smoke: SkyCut ${VERSION:-?} on macOS ${SYSTEM} failed (above)" >&2
  elif [ "${LAUNCH}" = 1 ]; then
    echo "✓ release smoke: SkyCut ${VERSION} launched and answered on macOS ${SYSTEM}"
  else
    echo "✓ release smoke (no launch): SkyCut ${VERSION}'s download, signatures, version and helpers check out on macOS ${SYSTEM}"
  fi
  if [ "${MOUNTED}" = 1 ]; then # never rm under a volume that is still attached
    echo "✗ the DMG is still attached at ${MOUNT}; ${WORK} is left as it is" >&2
    exit "${status}"
  fi
  rm -rf "${WORK}/app" "${WORK}/SkyCut.dmg" "${MOUNT}"
  case "${OUT}" in "${WORK}"/*) ;; *) rm -rf "${WORK}" ;; esac
  exit "${status}"
}
trap cleanup EXIT

# fetch <url> <file> <what>: one GET like the update client's: its User-Agent, no cache, no redirect followed, only a 200.
fetch() {
  local url="$1" file="$2" what="$3" code
  code="$(curl --silent --show-error --retry 3 --max-time 900 --user-agent SkyCut --header 'Cache-Control: no-cache' \
    --output "${file}" --write-out '%{http_code}' "${url}")" || die "could not fetch ${what}: ${url}"
  [ "${code}" = 200 ] \
    || die "${what} answered HTTP ${code}, not 200: ${url} (the update client follows no redirect and takes only a 200)"
}

# ---- What to smoke ----
FEED_SIZE="" FEED_MINIMUM=""
if [ "${FEED}" = 1 ]; then
  echo "==> the live feed: ${FEED_URL}"
  fetch "${FEED_URL}" "${WORK}/feed.json" "the feed"
  [ "$(stat -f %z "${WORK}/feed.json")" -le 65536 ] || die "the feed is over 64 KB, which the update client refuses"
  FIELDS="$(python3 -I "${HERE}/probe.py" feed "${WORK}/feed.json")" || die "the feed is not what SkyCut reads"
  { read -r VERSION; read -r URL; read -r SHA; read -r FEED_SIZE; read -r FEED_MINIMUM; } <<<"${FIELDS}"
fi
SHA="$(printf '%s' "${SHA}" | tr 'A-F' 'a-f')"
url_rule='^https://downloads\.skylu\.ai/skycut/[A-Za-z0-9._-]+\.dmg$'
sha_rule='^[0-9a-f]{64}$'
version_rule='^[0-9]+(\.[0-9]+){1,3}$'
[[ "${URL}" =~ ${url_rule} ]] || die "the DMG must be at https://downloads.skylu.ai/skycut/<name>.dmg, not「${URL}」"
[[ "${SHA}" =~ ${sha_rule} ]] || die "the SHA-256 must be 64 hex digits, not「${SHA}」"
[[ "${VERSION}" =~ ${version_rule} ]] || die "the version must look like 0.18.81, not「${VERSION}」"
note "DMG ${URL} (SHA-256 ${SHA}), version ${VERSION}"

# ---- Before the launch: nothing of the package runs until all of this passes ----
echo "==> download and SHA-256"
DMG="${WORK}/SkyCut.dmg"
# Run it only after the upload: the CDN caches a 404 for hours (docs/bugfixes/2026-11-05-release-download-cached-404.md).
fetch "${URL}" "${DMG}" "the DMG"
GOT="$(shasum -a 256 "${DMG}" | awk '{ print $1 }')"
[ "${GOT}" = "${SHA}" ] || die "the download's SHA-256 is ${GOT}, not ${SHA}"
SIZE="$(stat -f %z "${DMG}")"
if [ -n "${FEED_SIZE}" ] && [ "${SIZE}" != "${FEED_SIZE}" ]; then die "the download has ${SIZE} bytes, the feed says ${FEED_SIZE}"; fi
note "downloaded ${SIZE} bytes (HTTP 200, no redirect), SHA-256 matches"

echo "==> Gatekeeper on this runner"
STATUS="$(spctl --status 2>&1 || true)"
if [ "${STATUS}" != "assessments enabled" ] && [ "${LAUNCH}" = 1 ]; then
  sudo -n spctl --global-enable 2>/dev/null || sudo -n spctl --master-enable 2>/dev/null || true
  STATUS="$(spctl --status 2>&1 || true)"
fi
[ "${STATUS}" = "assessments enabled" ] || die "Gatekeeper is not assessing here (spctl --status:「${STATUS}」): no verdict to trust"
assessed() { # $1 = label; the rest = the spctl command. Gatekeeper's «Notarized Developer ID» or the run stops here.
  local label="$1" verdict
  shift
  verdict="$("$@" 2>&1)" || { printf '%s\n' "${verdict}" | sed 's/^/    /' >&2; die "${label}: Gatekeeper rejects it, so nothing of it runs"; }
  printf '%s\n' "${verdict}" | sed 's/^/    /'
  case "${verdict}" in
    *"source=Notarized Developer ID"*) note "${label}: Gatekeeper accepts it, Notarized Developer ID" ;;
    *) die "${label}: Gatekeeper's verdict names no «Notarized Developer ID», so nothing of it runs" ;;
  esac
}

echo "==> the DMG: stapled ticket, Gatekeeper"
xcrun stapler validate "${DMG}" || die "the DMG has no valid stapled ticket: stopped before mounting it"
assessed "the DMG" spctl --assess --type open --context context:primary-signature -vv "${DMG}"

echo "==> the App, copied out of the read-only DMG"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "${MOUNT}" "${DMG}" >/dev/null || die "could not mount the DMG read-only"
MOUNTED=1
[ -d "${MOUNT}/SkyCut.app" ] || die "the DMG holds no SkyCut.app"
ditto "${MOUNT}/SkyCut.app" "${APP}" || die "could not copy SkyCut.app out of the DMG"
hdiutil detach "${MOUNT}" -quiet || die "could not detach the DMG"
MOUNTED=0
codesign --verify --deep --strict --verbose=2 "${APP}" 2>&1 | sed 's/^/    /' \
  || die "codesign --verify --deep --strict fails: stopped before anything of the App runs"
xcrun stapler validate "${APP}" || die "the App has no valid stapled ticket: stopped before anything of it runs"
assessed "the App" spctl --assess --type execute -vv "${APP}"
PLIST="${APP}/Contents/Info.plist"
APP_VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "${PLIST}")"
[ "${APP_VERSION}" = "${VERSION}" ] || fail "the App says version ${APP_VERSION}, not ${VERSION}"
for binary in MacOS/SkyCut Helpers/skycut-mcp Helpers/skycut-web-motion Helpers/ffmpeg; do
  archs="$(lipo -archs "${APP}/Contents/${binary}")"
  [ "${archs}" = arm64 ] || fail "${binary} is built for「${archs}」, not arm64"
done
note "App version ${APP_VERSION}; SkyCut, skycut-mcp, skycut-web-motion and ffmpeg are arm64"

MINIMUM="$(plutil -extract LSMinimumSystemVersion raw -o - "${PLIST}")"
note "this runner: macOS ${SYSTEM} ($(sw_vers -buildVersion)); the App's LSMinimumSystemVersion: ${MINIMUM}${FEED_MINIMUM:+ (the feed: ${FEED_MINIMUM})}"
if [ "${MINIMUM%%.*}" != "${SYSTEM%%.*}" ]; then
  if [ "${LAUNCH}" = 1 ]; then
    fail "the App's oldest macOS is ${MINIMUM}, this runner has ${SYSTEM}: run the smoke on a macos-${MINIMUM%%.*} runner, or it proves nothing about the oldest supported macOS"
  else
    echo "  (no launch: macOS ${SYSTEM} is not the App's oldest, ${MINIMUM}; the launch would refuse that)"
  fi
fi

# ---- From here on code of the bundle runs (dlopen, helpers, launch): reports after this mark count at every exit ----
touch "${MARKER}"
echo "==> the main binary's libraries on macOS ${SYSTEM} (information: the launch is the test)"
python3 -I "${HERE}/probe.py" dylibs "${APP}/Contents/MacOS/SkyCut" || echo "  (could not list the libraries)"
# Seconds-bounded run of a bundle executable: perl's alarm ends it (macOS has no timeout command).
bounded() { perl -e 'alarm shift; exec @ARGV' "$@"; }

echo "==> the helpers start on this macOS"
FFMPEG_VERSION="$(bounded 30 "${APP}/Contents/Helpers/ffmpeg" -hide_banner -version 2>&1)" || fail "the packaged ffmpeg does not run"
note "ffmpeg: $(sed -n 1p <<<"${FFMPEG_VERSION}")"
set +e
MOTION="$(printf '{}\n' | bounded 30 "${APP}/Contents/Helpers/skycut-web-motion" 2>"${WORK}/motion.err")"
MOTION_STATUS=$?
set -e
if [ "${MOTION_STATUS}" = 2 ] && [ "$(grep -c . <<<"${MOTION}" || true)" = 1 ]; then
  note "skycut-web-motion: refuses an empty request with one result line and exit 2, as built"
else
  cat "${WORK}/motion.err" >&2 || true
  fail "skycut-web-motion should answer {} with one line and exit 2 (exit ${MOTION_STATUS}):「${MOTION}」"
fi

# ---- Launch and use ----
if [ "${LAUNCH}" = 1 ]; then
  echo "==> launch: open -g, then 45 s"
  open -g "${APP}" || die "open -g could not launch ${APP}"
  for _ in $(seq 1 60); do
    PID="$(osascript -l JavaScript "${HERE}/windows.js" pid "${APP}" 2>/dev/null || true)"
    [ -n "${PID}" ] && break
    sleep 1
  done
  [ -n "${PID}" ] || die "no SkyCut process from ${APP} within 60 s of open -g"
  note "SkyCut started, pid ${PID}"
  alive=1
  for _ in $(seq 1 45); do
    if ! kill -0 "${PID}" 2>/dev/null; then alive=0; break; fi
    sleep 1
  done
  if [ "${alive}" = 1 ]; then
    WINDOWS="$(osascript -l JavaScript "${HERE}/windows.js" windows "${PID}" 2>/dev/null || true)"
    COUNT="$(grep -c '^window:' <<<"${WINDOWS}" || true)"
    printf '%s\n' "${WINDOWS}" | sed 's/^/    /'
    if [ "${COUNT}" -ge 1 ]; then
      note "alive after 45 s with ${COUNT} on-screen window(s) of its own"
    else
      fail "alive after 45 s, but no ordinary on-screen window of its own"
    fi
  else
    fail "SkyCut (pid ${PID}) exited within 45 s of the launch"
  fi
fi

echo "==> skycut-mcp: initialize and tools/list"
MCP_OUT="$(printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"release-smoke","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  | SRTFLOW_MCP_NO_LAUNCH=1 bounded 30 "${APP}/Contents/Helpers/skycut-mcp")" || fail "skycut-mcp failed or took over 30 s"
if MCP_LINE="$(printf '%s\n' "${MCP_OUT}" | python3 -I "${HERE}/probe.py" mcp "${VERSION}")"; then
  note "skycut-mcp:${MCP_LINE#*:}"
else
  printf '%s\n' "${MCP_LINE}"
  fail "skycut-mcp's handshake is wrong"
fi

if [ "${LAUNCH}" = 1 ]; then
  echo "==> screenshot (best effort), then TERM"
  screencapture -x -t png "${OUT}/screen.png" 2>/dev/null || echo "  (no screenshot)"
  kill -TERM "${PID}" 2>/dev/null || true
  for _ in $(seq 1 20); do
    kill -0 "${PID}" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "${PID}" 2>/dev/null; then
    echo "  (still running 20 s after TERM: killed; information, not a failure)"
    kill -KILL "${PID}" 2>/dev/null || true
  else
    note "exited after TERM"
  fi
  PID=""
fi
# The exit collects the reports (cleanup) and gives the verdict.
exit 0
