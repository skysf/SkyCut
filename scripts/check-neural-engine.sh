#!/usr/bin/env bash
# SkyCut never waits on a busy Neural Engine compile service, shows it, and lets the person restart it
# (docs/plans/2026-12-18-neural-engine-status.md section 9), with real App objects and no stuck service: injected clocks, a fake
# service, work that never answers. What each group pins: checks/NeuralEngine/Main.swift. Isolated bundle id per run; never
# signals a process, never runs the real restart, never touches the user's App, projects or keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
ROOT="$(mktemp -d)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.neuralenginecheck)"
APP="${ROOT}/NeuralEngineCheck.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${ROOT}/work"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>NeuralEngineCheck</string>
<key>CFBundleName</key><string>NeuralEngineCheck</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
</dict></plist>
PLIST
# The resource bundle at both places Bundle.module looks, and the string tables flat in Contents/Resources (as build-app.sh
# does), so the words are checked in the App's languages.
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
for table in "${BUILD_DIR}/SrtFlow_SrtFlow.bundle"/*.lproj; do
  ditto "${table}" "${APP}/Contents/Resources/$(basename "${table}")"
done
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" \
  checks/NeuralEngine/Main.swift checks/NeuralEngine/StateChecks.swift checks/NeuralEngine/ServiceChecks.swift \
  checks/NeuralEngine/ReportChecks.swift checks/NeuralEngine/MonitorChecks.swift checks/NeuralEngine/WorkChecks.swift \
  checks/NeuralEngine/IsolationChecks.swift checks/NeuralEngine/PromptReplyChecks.swift checks/NeuralEngine/RestartChecks.swift \
  checks/NeuralEngine/RestartScriptChecks.swift checks/NeuralEngine/RequestChecks.swift checks/NeuralEngine/RecoveryChecks.swift \
  checks/NeuralEngine/DeadlineChecks.swift checks/NeuralEngine/UnreadFrameChecks.swift checks/NeuralEngine/ChildChecks.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/NeuralEngineCheck"
# 24 one-second test patterns, each unlike the one before (a hard cut at every second), with a tone: a shots look, a timeline
# look, subject focus and listen describe all have something to read.
FFMPEG="${SRTFLOW_FFMPEG:-${PWD}/vendor/ffmpeg}"
: > "${ROOT}/work/parts.txt"
index=0
for source in testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars smptebars testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars \
  smptebars testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars smptebars testsrc2 smptehdbars rgbtestsrc yuvtestsrc pal75bars smptebars; do
  "${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "${source}=size=640x360:rate=24" -t 1 -c:v libx264 -preset ultrafast \
    -pix_fmt yuv420p "${ROOT}/work/part${index}.mp4"
  printf "file '%s'\n" "${ROOT}/work/part${index}.mp4" >> "${ROOT}/work/parts.txt"
  index=$((index + 1))
done
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f concat -safe 0 -i "${ROOT}/work/parts.txt" \
  -f lavfi -i "sine=frequency=440:duration=24" -map 0:v -map 1:a -c:v copy -c:a aac -shortest "${ROOT}/work/shots.mp4"
# A file macOS opens but can't fully read: every frame its own (no frame needs another), the index at the front, and the last
# three quarters of its pictures cut off (a download that stopped); and a file with sound only.
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "testsrc2=size=640x360:rate=24:duration=24" \
  -f lavfi -i "sine=frequency=440:duration=24" -c:v libx264 -preset ultrafast -g 1 -pix_fmt yuv420p -c:a aac -movflags +faststart \
  "${ROOT}/work/entire.mp4"
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "sine=frequency=440:duration=3" -c:a aac "${ROOT}/work/tone.m4a"
python3 - "${ROOT}/work/entire.mp4" "${ROOT}/work/damaged.mp4" <<'PYTHON'
import sys
data = open(sys.argv[1], "rb").read()
start = data.index(b"mdat") + 4
open(sys.argv[2], "wb").write(data[:start + (len(data) - start) // 4])
PYTHON
# And one macOS can't open at all: its index comes last and isn't written yet.
head -c 200000 "${ROOT}/work/shots.mp4" > "${ROOT}/work/unfinished.mp4"
SRTFLOW_NEURAL_ENGINE_CHECK_DIR="${ROOT}/work" SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
python3 - "${APP}/Contents/MacOS/NeuralEngineCheck" <<'PYTHON'
import subprocess
import sys
# The watchdog is a plain process timeout (not in Swift's thread pool): a call that never answers turns this check red.
with subprocess.Popen([sys.argv[1]], stdin=subprocess.DEVNULL) as check:
    try:
        code = check.wait(timeout=300)
    except subprocess.TimeoutExpired:
        print("Neural Engine checks timed out; sampling the isolated check before stopping it", flush=True)
        try:
            subprocess.run(["/usr/bin/sample", str(check.pid), "1", "1", "-file", "/dev/stdout"], timeout=15, check=False)
        finally:
            check.kill()
            check.wait()
        raise
    if code:
        raise subprocess.CalledProcessError(code, [sys.argv[1]])
PYTHON
