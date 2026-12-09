#!/usr/bin/env bash
# 进程内冒烟：起一个 SrtFlowDev.app，按脚本在它**自己的窗口里**点 / 拖 / 滚 / 按键，
# 不动真鼠标、不抢前台 —— 人正在用这台机器时也能跑（原理见 Sources/SrtFlow/SmokeDriver.swift，
# 步骤表的格式见 Sources/SrtFlow/SmokeScript.swift，流程见 docs/testing/gui-smoke-testing.md
# 「四之六」）。
#
# 用法：
#   scripts/gui-smoke/in-process/run.sh <脚本.json> [工程.srtflowproj]
#
#   工程**会被自动保存改写** —— 传一份拷贝，别传用户的原件 (it takes only a project in a folder copy-project.sh made).
#   结果：<脚本名>.run.XXXXXX/<脚本名>.out.json, in a new folder next to the steps file for each run (the log and the screenshots a
#   snapshot asks for land there too): a run never overwrites or deletes an earlier one's files.
#   It always builds first (about 2 s when nothing changed): products copied from the bin path without a build in this run
#   can be stale. SKIP_BUILD=1 skipped it until 2026-12-10 (docs/bugfixes/2026-12-10-swiftpm-default-build-system.md).
set -euo pipefail
cd "$(dirname "$0")/../../.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
REPO="$(pwd)"

if [ $# -lt 1 ] || [ ! -f "$1" ]; then
  echo "✗ 用法：$0 <脚本.json> [工程.srtflowproj]" >&2
  exit 2
fi
SCRIPT="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
PROJECT=""
if [ $# -ge 2 ]; then PROJECT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; fi
STEPS="$(basename "${SCRIPT}" .json)"
# The project is auto-saved while the smoke runs, so it must be a copy these scripts made (copy-project.sh marks its folder):
# never the user's own project or a folder of theirs (scripts/test-app-cleanup.sh, rule 1).
if [ -n "${PROJECT}" ] && ! test_folder_made "$(dirname "${PROJECT}")"; then
  echo "✗ ${PROJECT} is not in a copy made by scripts/gui-smoke/in-process/copy-project.sh: copy it first." >&2
  exit 2
fi

# One run of the dev identity at a time (scripts/test-app-cleanup.sh, rule 2). Every run is com.srtflow.SrtFlowDev, the id
# gui-smoke-testing.md §1 also has testers assemble by hand, and a run's end deletes that identity's data folders (caches,
# recording journal). So a run holds the id from here to its end, in the per-user holds folder whatever TMPDIR it has: it is
# refused, touching nothing, while another run holds it or a SrtFlowDev runs that no run holds (one started by hand).
DEV_ID=com.srtflow.SrtFlowDev
RUN_NAME="in-process $$"
test_identity_hold "${DEV_ID}" "${RUN_NAME}" "the in-process smoke $$ for ${SCRIPT}" || exit 2
trap 'test_identity_release "${DEV_ID}" "${RUN_NAME}"' EXIT
test_app_exit_signals

# ---- 1. 编译（Rosetta 终端下必须显式 arm64，见 docs/build/build-and-packaging.md）----
echo "==> swift build --arch arm64"
BUILD_OUT="$(swiftpm build --arch arm64 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BIN_DIR="$(swiftpm build --arch arm64 --show-bin-path)"

# ---- 2. 组装 SrtFlowDev.app：改名、换 bundle id，避开常开着的正式版 ----
APP_ROOT="$(mktemp -d)"
APP="${APP_ROOT}/SrtFlowDev.app"
trap 'remove_test_app "${APP}" ""; rm -rf -- "${APP_ROOT}"; test_identity_release "${DEV_ID}" "${RUN_NAME}"' EXIT
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN_DIR}/SrtFlow" "${APP}/Contents/MacOS/SrtFlowDev"
cp -R "${BIN_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/"
cp -R "${BIN_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/"
cp packaging/Info.plist "${APP}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable SrtFlowDev" "${APP}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName SrtFlowDev" "${APP}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${DEV_ID}" "${APP}/Contents/Info.plist"
# 两份资源包不加 --deep 会报 "In subcomponent"（gui-smoke-testing.md 第一节）。
codesign --force --deep --sign - "${APP}" >/dev/null 2>&1

# ---- 3. 后台起进程（-g：不抢前台；环境变量用 --env 带进去）----
# Just before the launch: a SrtFlowDev started by hand during the build is not this run's, and its data stays.
if test_identity_app_runs "${DEV_ID}"; then
  echo "✗ A SrtFlowDev started meanwhile (it is ${DEV_ID} too): quit it, then run this again." >&2
  exit 2
fi
# At the end: this run's app, then the identity's data while this run holds it and no other SrtFlowDev runs.
cleanup() {
  stop_test_app "${APP}/Contents/MacOS/SrtFlowDev"
  if test_identity_mine "${DEV_ID}" "${RUN_NAME}"; then
    remove_test_app "${APP}" "${DEV_ID}"
  else
    remove_test_app "${APP}" ""
  fi
  rm -rf -- "${APP_ROOT}"
  test_identity_release "${DEV_ID}" "${RUN_NAME}"
}
trap cleanup EXIT
OUT_DIR="$(mktemp -d "$(dirname "${SCRIPT}")/${STEPS}.run.XXXXXX")"
OUT="${OUT_DIR}/${STEPS}.out.json"
LOG="${OUT_DIR}/${STEPS}.log"
OPEN_ARGS=(-g -n
  --env "SRTFLOW_SMOKE_SCRIPT=${SCRIPT}"
  --env "SRTFLOW_SMOKE_OUT=${OUT}"
  --env "SRTFLOW_SMOKE_MUTE=1"
  --env "SRTFLOW_FFMPEG=${REPO}/vendor/ffmpeg"
  --stderr "${LOG}")
if [ -n "${PROJECT}" ]; then OPEN_ARGS+=(--env "SRTFLOW_SMOKE_PROJECT=${PROJECT}"); fi
# 音频引擎的开关（docs/architecture/audio-engine.md）：设了就带进去，不设就是正式版那条路。
if [ -n "${SRTFLOW_AUDIO_ENGINE:-}" ]; then OPEN_ARGS+=(--env "SRTFLOW_AUDIO_ENGINE=${SRTFLOW_AUDIO_ENGINE}"); fi
echo "==> 起 SrtFlowDev（后台，不抢前台）"
open "${OPEN_ARGS[@]}" -a "${APP}" --args -mainWindowSection videoEdit

PID=""
for _ in $(seq 1 100); do
  PID="$(pgrep -n -f -- "$(test_app_literal "${APP}/Contents/MacOS/SrtFlowDev")" || true)"
  [ -n "${PID}" ] && break
  sleep 0.1
done
if [ -z "${PID}" ]; then
  echo "✗ SrtFlowDev 没起来，看 ${LOG}" >&2
  exit 1
fi

# ---- 4. 替它拍截图：App 写 <名字>.request（内容是窗口号），这边拍 <名字>.png ----
DEADLINE=$(( $(date +%s) + 900 ))
while kill -0 "${PID}" 2>/dev/null; do
  for request in "${OUT_DIR}"/*.request; do
    [ -e "${request}" ] || continue
    WINDOW="$(cat "${request}")"
    NAME="$(basename "${request}" .request)"
    screencapture -l "${WINDOW}" -o -x "${OUT_DIR}/${NAME}.png" || echo "⚠️  截图 ${NAME} 失败（锁屏？）" >&2
    rm -f "${request}"
  done
  if [ "$(date +%s)" -gt "${DEADLINE}" ]; then
    echo "✗ 900 秒还没跑完，杀掉" >&2
    kill "${PID}" 2>/dev/null || true
    exit 1
  fi
  sleep 0.1
done

# ---- 5. 结果 ----
if [ ! -f "${OUT}" ]; then
  echo "✗ 没有结果文件，看日志：${LOG}" >&2
  tail -20 "${LOG}" >&2 || true
  exit 1
fi
if grep -c '"error"' "${OUT}" >/dev/null; then
  echo "✗ 脚本出错：" >&2
  grep '"error"' "${OUT}" >&2 || true
  exit 1
fi
echo "✓ 跑完：${OUT}"
