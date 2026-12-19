#!/usr/bin/env bash
# The edit receipt's App side (docs/plans/2026-12-17-edit-receipt.md, docs/architecture/edit-receipt.md), on real App objects:
# every stored timeline field compared or left out with a reason (EditSnapshotFields); the snapshot adapter and the whole
# analysis on real timelines and media (a no-op split, a deleted sentence with its clean
# cut, a cut inside a word, a muted master, an upscaled clip's identity), content hashes, the project word store (merge per
# locale, a file of another schema left alone, two writes at once, Save As carrying words into a folder that has some), the
# rolling baseline (captured at commit, only forward) and get_timeline changes=true / since through the real router; the
# receipt's fixes, and the AI banner popover's own read, its fixes kept apart from the AI's and when it reads.
# The pure rules are checked in SrtFlowSharedChecks. Isolated bundle id (its own preferences and data folders), temporary
# projects, media and versions root: never touches the user's SkyCut, keychain or Application Support. Links the full App.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.editreceiptcheck)"
ROOT="$(mktemp -d)"
APP="${ROOT}/EditReceiptCheck.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${ROOT}/work" "${ROOT}/versions"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>EditReceiptCheck</string>
<key>CFBundleName</key><string>EditReceiptCheck</string>
</dict></plist>
PLIST
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" \
  checks/Shared/IsolatedRun.swift \
  checks/EditReceipt/Main.swift checks/EditReceipt/FieldChecks.swift checks/EditReceipt/AdapterChecks.swift \
  checks/EditReceipt/IdentityChecks.swift checks/EditReceipt/TranscriptionChecks.swift checks/EditReceipt/WordStoreChecks.swift \
  checks/EditReceipt/ToolChecks.swift checks/EditReceipt/RetryChecks.swift checks/EditReceipt/HandsOffChecks.swift \
  checks/EditReceipt/FixChecks.swift checks/EditReceipt/FixBackChecks.swift checks/EditReceipt/PopoverChecks.swift \
  checks/EditReceipt/PopoverReadChecks.swift \
  checks/EditReceipt/RoundTimeChecks.swift checks/EditReceipt/ShotFixtures.swift checks/EditReceipt/ShotChecks.swift \
  checks/EditReceipt/ShotTieChecks.swift checks/EditReceipt/ShotCostChecks.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/EditReceiptCheck"
FFMPEG="${SRTFLOW_FFMPEG:-${PWD}/vendor/ffmpeg}"
# A take that sounds like speech without words: three sentences of four 0.3 s tone bursts, a word every 0.5 s, a second of
# silence between sentences (sentence starts 0.5, 3.3 and 6.1 s); 9 s, PCM in a .mov so no encoder delay moves a word.
python3 -I - "${ROOT}/work/talk.wav" <<'PYTHON'
import math, struct, sys, wave
rate, seconds = 48000, 9.0
starts = [s + 0.5 * k for s in (0.5, 3.3, 6.1) for k in range(4)]
frames = bytearray()
for n in range(int(rate * seconds)):
    t = n / rate
    loud = any(start <= t < start + 0.3 for start in starts)
    frames += struct.pack("<h", int(12000 * math.sin(2 * math.pi * 440 * t)) if loud else 0)
with wave.open(sys.argv[1], "wb") as out:
    out.setnchannels(1)
    out.setsampwidth(2)
    out.setframerate(rate)
    out.writeframes(bytes(frames))
PYTHON
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i color=c=0x2B5D34:s=160x90:r=24 -i "${ROOT}/work/talk.wav" \
  -t 9 -c:v libx264 -g 1 -pix_fmt yuv420p -c:a pcm_s16le "${ROOT}/work/talk.mov"
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i "sine=frequency=220:sample_rate=48000:duration=6" \
  -c:a pcm_s16le "${ROOT}/work/music.wav"
# Codex CXRCPT2 G's numbers: silence until 1.024 s (24 level windows of 2,048 samples), then a word at -6 dBFS to 2.5 s.
python3 -I - "${ROOT}/work/edge.wav" <<'PYTHON'
import math, struct, sys, wave
rate, seconds, quiet = 48000, 2.5, 49152
frames = bytearray()
for n in range(int(rate * seconds)):
    frames += struct.pack("<h", 0 if n < quiet else int(16384 * math.sin(2 * math.pi * 440 * n / rate)))
with wave.open(sys.argv[1], "wb") as out:
    out.setnchannels(1)
    out.setsampwidth(2)
    out.setframerate(rate)
    out.writeframes(bytes(frames))
PYTHON
SRTFLOW_EDIT_RECEIPT_CHECK_DIR="${ROOT}/work" SRTFLOW_VERSIONS_ROOT="${ROOT}/versions" SRTFLOW_FFMPEG="${FFMPEG}" \
SRTFLOW_RECEIPT_TRANSCRIBE=0 SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
python3 - "${APP}/Contents/MacOS/EditReceiptCheck" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=240, check=True)
PYTHON
