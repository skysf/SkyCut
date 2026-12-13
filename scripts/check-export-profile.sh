#!/usr/bin/env bash
# 真实进程收尾/双管道/错误/取消，以及导出任务、阶段计时、编码与 PNG 解码计数；只用合成测试工程。
# Also the export panel's folder window and destination (fake panel / fake stuck drive / one slowed real delivery):
# nothing there waits on the main thread (docs/bugfixes/2026-11-18-export-folder-chooser-freezes-app.md); the same for
# export_video's folder (docs/bugfixes/2026-11-19-ai-export-folder-checked-on-main-thread.md). Parallel AI exports never
# share a name and never replace a file (docs/bugfixes/2026-11-19-parallel-ai-exports-pick-the-same-name.md); the export
# panel writes the file it checked (docs/bugfixes/2026-11-19-export-panel-checks-one-folder-writes-another.md).
# Compress / Burn In never overwrite or delete a file that is not the job's own
# (docs/bugfixes/2026-11-19-compress-burn-overwrite-and-delete.md). The AI encode tools look at the files they are given,
# and read and write subtitle files, off the main thread (docs/bugfixes/2026-11-19-ai-encode-inputs-on-main-thread.md).
# A Burn In subtitle's unsaved edits are asked about before a video's ✕, Clear Finished or another subtitle file drops them
# (docs/bugfixes/2026-11-28-burn-in-subtitle-edits-dropped-unasked.md); the editor's Export As writes only the subtitle it
# was pressed for, unedited (docs/bugfixes/2026-11-28-subtitle-replace-writes-another-subtitle.md).
# A normal Quit stops every ffmpeg and removes only the jobs' own unfinished files, and the launch sweep ends only orphaned
# SkyCut ffmpeg, on processes the check starts itself (docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md).
# AI editing on every plan and the account check (2026-12-11, checks/ExportProfile/PlanChecks.swift): every tool gets past the
# router under every licence; no AI call waits for the account (while it is being checked, edits and reads answer and cloud calls
# answer account_checking at once, asking nothing); exports decide by the snapshot at their project's line and the licence when
# the encode starts, checked in the files' pixels (a fake Sky Studio on a loopback address and a fake keychain read; the account
# writes nothing under the login home).
# What a film is exported with when nobody chose anything (x264 medium since 2026-12-13, read in the delivered file), and settings
# remembered under the old default (checks/ExportProfile/RememberedSettingsChecks.swift).
# One-click Connect on the real account (checks/ExportProfile/ConnectAccountChecks.swift, 2026-12-11): a Connect in progress is
# unsettled for AI calls (account_checking; Allow… pending: the keychain reason), the promote is one generation-checked write and
# never migrates the voice grant, late /me and grant answers for an older generation are dropped; a paste is recorded only once
# written, the launch's retry never deletes a key re-pasted, Connect finishes an older Disconnect's delete first (ConnectHandoverChecks).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.exportprofilecheck)"
ROOT="$(mktemp -d)"
APP="${ROOT}/ExportProfileCheck.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Helpers" "${ROOT}/work"
# The orphan sweep checks' stand-in for the bundled ffmpeg, in this check app's own Helpers (OrphanSweepChecks).
xcrun clang -O2 -o "${APP}/Contents/Helpers/ffmpeg" checks/ExportProfile/FakeFFmpeg.c
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>ExportProfileCheck</string>
<key>CFBundleName</key><string>ExportProfileCheck</string>
</dict></plist>
PLIST
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
cp Sources/SrtFlow/Resources/watermark-logo.svg "${APP}/Contents/Resources/watermark-logo.svg"
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" \
  checks/Shared/IsolatedRun.swift \
  checks/Shared/ScratchDefaults.swift \
  checks/ExportProfile/Main.swift checks/ExportProfile/Runner.swift checks/ExportProfile/ProcessChecks.swift \
  checks/ExportProfile/HardwareFallbackChecks.swift checks/ExportProfile/RememberedSettingsChecks.swift \
  checks/ExportProfile/FileChooserChecks.swift checks/ExportProfile/FileWindowsChecks.swift checks/ExportProfile/SaveAnswerChecks.swift \
  checks/ExportProfile/DestinationChecks.swift \
  checks/ExportProfile/AIExportFolderChecks.swift checks/ExportProfile/ExportTargetChecks.swift \
  checks/ExportProfile/PanelTargetChecks.swift checks/ExportProfile/SubtitlePanelChecks.swift \
  checks/ExportProfile/EncodeQueueChecks.swift \
  checks/ExportProfile/QuitStopChecks.swift checks/ExportProfile/OrphanSelectionChecks.swift checks/ExportProfile/OrphanSweepChecks.swift \
  checks/ExportProfile/EncodeOffMainChecks.swift checks/ExportProfile/EncodeInputsOffMainChecks.swift \
  checks/Shared/SubtitleEditsBench.swift checks/ExportProfile/SubtitleEditsChecks.swift \
  checks/ExportProfile/SubtitleExportChecks.swift \
  checks/ExportProfile/PlanChecks.swift checks/ExportProfile/PlanLaunchChecks.swift checks/ExportProfile/PlanHeldChecks.swift \
  checks/ExportProfile/PlanExportChecks.swift checks/ExportProfile/PlanExportLineChecks.swift \
  checks/ExportProfile/PlanExportQueueChecks.swift checks/ExportProfile/PlanStateChecks.swift checks/ExportProfile/PlanSkyStudio.swift \
  checks/ExportProfile/ConnectAccountChecks.swift checks/ExportProfile/ConnectHandoverChecks.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/ExportProfileCheck"
FFMPEG="${SRTFLOW_FFMPEG:-${PWD}/vendor/ffmpeg}"
"${FFMPEG}" -hide_banner -loglevel error -nostdin -f lavfi -i color=c=blue:s=320x180:r=30 \
  -f lavfi -i sine=frequency=440:sample_rate=48000 -t 2 -c:v libx264 -g 1 -pix_fmt yuv420p -c:a aac "${ROOT}/work/source.mp4"
# The hang guard: the whole binary took 145 s on CI's runners before the plan checks grew to about 25 short exports (PR #603
# round 3 of review: both presets, both queues, the logo read in pixels; about 60 s of the run on an M1).
SRTFLOW_EXPORT_PROFILE_CHECK_DIR="${ROOT}/work" SRTFLOW_FFMPEG="${FFMPEG}" \
SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
python3 - "${APP}/Contents/MacOS/ExportProfileCheck" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=300, check=True)
PYTHON
