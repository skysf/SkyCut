#!/usr/bin/env bash
# Off-screen pictures of Clean Up Motion Files… (the dialog in all its forms, the bar over the preview in each state at two widths) in en / zh-Hans /
# es and both themes, for PR images and a look before a release. Usage: scripts/render-motion-cleanup.sh <output folder>
# Needs a graphical session (real NSWindows, placed behind everything, never activated) and Screen Recording for the terminal
# (screencapture; SRTFLOW_RENDER_DRAW_FALLBACK=1 draws without it); **not in check-all.sh**. Isolated bundle id; opens no project, deletes nothing,
# touches nothing of the user's. Links the full App's object files. docs/architecture/web-motion-renderer.md, section 17.
set -euo pipefail
OUT_DIR="${1:?usage: scripts/render-motion-cleanup.sh <new output folder>}"
. "$(dirname "$0")/test-app-cleanup.sh"
test_claim_folder "${OUT_DIR}" || exit 2 # a new folder this run claims (rule 1): it never writes into one that was there
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.motioncleanuprender)"
ROOT="$(mktemp -d)"
APP="${ROOT}/MotionCleanupRender.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>MotionCleanupRender</string>
<key>CFBundleName</key><string>MotionCleanupRender</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
# The resource bundle at both places Bundle.module looks, and the string tables flat in Contents/Resources (as build-app.sh
# does): with only the .bundle, Bundle.main has no localizations and every language renders in English.
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "${BUILD_DIR}/SrtFlow_SrtFlow.bundle" "${APP}/Contents/MacOS/SrtFlow_SrtFlow.bundle"
for table in "${BUILD_DIR}/SrtFlow_SrtFlow.bundle"/*.lproj; do
  ditto "${table}" "${APP}/Contents/Resources/$(basename "${table}")"
done
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -I "${BUILD_DIR}/Modules" \
  checks/Shared/IsolatedRun.swift \
  checks/MotionCleanupUI/Render.swift checks/OffscreenRender/Snapshot.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/MotionCleanupRender"
SRTFLOW_MOTION_CLEANUP_RENDER_OUT="${OUT_DIR}" \
python3 - "${APP}/Contents/MacOS/MotionCleanupRender" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=300, check=True)
PYTHON
