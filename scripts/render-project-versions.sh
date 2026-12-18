#!/usr/bin/env bash
# Off-screen renders of the saved-versions UI (the Versions sheet with and without versions, the AI banner's details naming the
# version from before the round) and of the round's receipt in that popover (six states, with one contact sheet of them per
# language and theme) in en / zh-Hans / es, forest and classic on dark, for PR images and a look before a release.
# Usage: scripts/render-project-versions.sh <output folder>
# Needs a graphical session (real NSWindows, placed behind everything, never activated) and Screen Recording for the terminal
# (screencapture); **not in check-all.sh**. Isolated bundle id, temporary projects / media / versions root; touches nothing of
# the user's. Links the full App's object files (like scripts/check-project-versions.sh). docs/architecture/project-versions.md.
set -euo pipefail
OUT_DIR="${1:?usage: scripts/render-project-versions.sh <new output folder>}"
. "$(dirname "$0")/test-app-cleanup.sh"
test_claim_folder "${OUT_DIR}" || exit 2 # a new folder this run claims (rule 1): it never writes into one that was there
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.projectversionsrender)"
ROOT="$(mktemp -d)"
APP="${ROOT}/ProjectVersionsRender.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${ROOT}/work" "${ROOT}/versions"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>ProjectVersionsRender</string>
<key>CFBundleName</key><string>ProjectVersionsRender</string>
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
  checks/ProjectVersionsUI/Render.swift checks/ProjectVersionsUI/ReceiptRender.swift checks/OffscreenRender/Snapshot.swift \
  checks/OffscreenRender/ContactSheet.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/ProjectVersionsRender"
SRTFLOW_VERSIONS_RENDER_OUT="${OUT_DIR}" SRTFLOW_VERSIONS_RENDER_WORK="${ROOT}/work" SRTFLOW_VERSIONS_ROOT="${ROOT}/versions" \
SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
python3 - "${APP}/Contents/MacOS/ProjectVersionsRender" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=240, check=True)
PYTHON
