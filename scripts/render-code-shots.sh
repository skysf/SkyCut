#!/usr/bin/env bash
# Off-screen pictures of the code shots' UI (code-shots plan section 11), from sample values: moment ticks, a part seam and tied
# items' heads on timeline blocks (at two zooms, with each hover's bubble), the web-motion inspector's moments and two lines,
# and the AI banner's receipt with the new kinds of rows; en / zh-Hans / es, forest and classic on dark, one contact sheet per
# language and look. Usage: scripts/render-code-shots.sh <new output folder>
# Needs a graphical session (real NSWindows, placed behind everything, never activated) and Screen Recording for the terminal
# (screencapture; SRTFLOW_RENDER_DRAW_FALLBACK=1 draws without it); **not in check-all.sh**. Isolated bundle id, temporary
# projects / media / versions root; touches nothing of the user's. Links the full App's object files.
set -euo pipefail
OUT_DIR="${1:?usage: scripts/render-code-shots.sh <new output folder>}"
. "$(dirname "$0")/test-app-cleanup.sh"
test_claim_folder "${OUT_DIR}" || exit 2 # a new folder this run claims (rule 1): it never writes into one that was there
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.codeshotsrender)"
ROOT="$(mktemp -d)"
APP="${ROOT}/CodeShotsRender.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${ROOT}/work" "${ROOT}/versions"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>CodeShotsRender</string>
<key>CFBundleName</key><string>CodeShotsRender</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
# The resource bundle at both places Bundle.module looks, and the string tables flat in Contents/Resources (as build-app.sh does):
# with only the .bundle, Bundle.main has no localizations and every language renders in English.
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
for table in "${BUILD_DIR}/SrtFlow_SrtFlow.bundle"/*.lproj; do
  ditto "${table}" "${APP}/Contents/Resources/$(basename "${table}")"
done
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" \
  checks/Shared/IsolatedRun.swift \
  checks/CodeShotsUI/Render.swift checks/CodeShotsUI/TimelineScene.swift checks/ProjectVersionsUI/ReceiptRender.swift \
  checks/OffscreenRender/Snapshot.swift checks/OffscreenRender/ContactSheet.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/CodeShotsRender"
SRTFLOW_CODE_SHOTS_RENDER_OUT="${OUT_DIR}" SRTFLOW_CODE_SHOTS_RENDER_WORK="${ROOT}/work" SRTFLOW_VERSIONS_ROOT="${ROOT}/versions" \
SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
python3 - "${APP}/Contents/MacOS/CodeShotsRender" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=300, check=True)
PYTHON
