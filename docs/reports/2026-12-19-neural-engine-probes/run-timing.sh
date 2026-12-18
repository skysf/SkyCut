#!/bin/bash
# Neural Engine plan N1's quiet half and N3's look before / after (docs/reports/2026-12-19-neural-engine-probes.md): links
# TimingHarness.swift against the App build in .build into an isolated test bundle (its own id, nothing of the user's),
# makes the synthetic clips once, runs one mode, and removes the bundle and its data. From the repository root, under
# impl-briefs/tools/heavy-lock.sh:
#   run-timing.sh link <scratch folder> <name> [after]     # <scratch>/<name>.app from the current build (after: -D NEURAL_AFTER)
#   run-timing.sh run <scratch folder> <name> <normal|look>
#   run-timing.sh clean <scratch folder> <name>
set -euo pipefail
ACTION="${1:?usage: run-timing.sh link|run|clean <scratch folder> <name> …}"
SCRATCH="${2:?usage: run-timing.sh link|run|clean <scratch folder> <name> …}"
NAME="${3:?usage: run-timing.sh link|run|clean <scratch folder> <name> …}"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "${HERE}/../../.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
APP="${SCRATCH}/${NAME}.app"
MEDIA="${SCRATCH}/media"
FFMPEG="${SRTFLOW_FFMPEG:-${PWD}/vendor/ffmpeg}"

make_media() {
  [ -f "${MEDIA}/shots.mp4" ] && [ -f "${MEDIA}/subject.mp4" ] && return 0
  mkdir -p "${MEDIA}/parts"
  : > "${MEDIA}/parts/list.txt"
  local index=0 source
  # 24 two-second shots, each pattern unlike the one before it, so every join is a hard cut.
  for source in testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars smptebars testsrc2 smptehdbars rgbtestsrc yuvtestsrc \
    pal75bars smptebars testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars smptebars testsrc2 smptehdbars rgbtestsrc \
    yuvtestsrc pal75bars smptebars; do
    "${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "${source}=size=1280x720:rate=24" -t 2 -c:v libx264 \
      -preset ultrafast -pix_fmt yuv420p "${MEDIA}/parts/${index}.mp4"
    printf "file '%s'\n" "${MEDIA}/parts/${index}.mp4" >> "${MEDIA}/parts/list.txt"
    index=$((index + 1))
  done
  "${FFMPEG}" -hide_banner -loglevel error -nostdin -f concat -safe 0 -i "${MEDIA}/parts/list.txt" -c copy "${MEDIA}/shots.mp4"
  "${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "testsrc2=size=1280x720:rate=24" -t 15 -c:v libx264 \
    -preset ultrafast -pix_fmt yuv420p "${MEDIA}/subject.mp4"
}

case "${ACTION}" in
  link)
    BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
    ID="$(test_app_run_id "com.srtflow.SrtFlow.neuraltiming.${NAME}")"
    rm -rf "${APP}"
    mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
    cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${ID}</string>
<key>CFBundleExecutable</key><string>NeuralTiming</string>
<key>CFBundleName</key><string>NeuralTiming</string>
</dict></plist>
PLIST
    ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
    ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
    FLAGS=""
    [ "${4:-}" = after ] && FLAGS="-DNEURAL_AFTER"
    # shellcheck disable=SC2086
    nice xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" ${FLAGS} \
      "${HERE}/TimingHarness.swift" @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/NeuralTiming"
    make_media
    echo "linked ${APP} (${ID})"
    ;;
  run)
    MODE="${4:?run needs a mode: normal or look}"
    mkdir -p "${SCRATCH}/isolated-${NAME}"
    NEURAL_TIMING_DIR="${MEDIA}" SRTFLOW_FFMPEG="${FFMPEG}" SRTFLOW_SMOKE_SCRIPT="${SCRATCH}/isolated-${NAME}" SRTFLOW_SMOKE_MUTE=1 \
      nice python3 - "${APP}/Contents/MacOS/NeuralTiming" "${MODE}" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1], sys.argv[2]], stdin=subprocess.DEVNULL, timeout=900, check=True)
PYTHON
    ;;
  clean)
    ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP}/Contents/Info.plist" 2>/dev/null || true)"
    remove_test_app "${APP}" "${ID}"
    rm -rf "${SCRATCH}/isolated-${NAME}"
    ;;
  *)
    echo "usage: run-timing.sh link|run|clean <scratch folder> <name> …" >&2
    exit 64
    ;;
esac
