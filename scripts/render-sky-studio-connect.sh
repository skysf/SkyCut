#!/usr/bin/env bash
# Off-screen renders of Settings → Sky Studio in every one-click Connect state (not connected, paste, the code to type, no
# connection, finishing, Allow…, each line an attempt can end with, connected, a refused key, the lines after Disconnect), in
# en / zh-Hans / es, from the production SettingsWindowView driven through the real runner: for PR images and the comparison with
# the mockups (CONNECT0 §7.3, 2026-12-11).
# Usage: scripts/render-sky-studio-connect.sh <new output folder>
# Needs a graphical session (real NSWindows, placed behind everything, never activated) and Screen Recording for the terminal
# (screencapture; SRTFLOW_RENDER_DRAW_FALLBACK=1 draws without it); **not in check-all.sh**. A fake Sky Studio on a loopback address,
# a fake account port and an isolated bundle id: no browser, network, keychain or credits, nothing of the user's touched. Links the
# full App's object files (like scripts/render-paid-panels.sh). docs/architecture/sky-studio-account.md, "One-click Connect".
set -euo pipefail
OUT_DIR="${1:?usage: scripts/render-sky-studio-connect.sh <new output folder>}"
. "$(dirname "$0")/test-app-cleanup.sh"
test_claim_folder "${OUT_DIR}" || exit 2 # a new folder this run claims (rule 1): it never writes into one that was there
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
BUILD_OUT="$(swiftpm build --arch arm64 --product SrtFlow 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"
BUNDLE_ID="$(test_app_run_id com.srtflow.SrtFlow.connectrender)"
ROOT="$(mktemp -d)"
APP="${ROOT}/ConnectRender.app"
test_app_cleanup_on_exit "${APP}" "${ROOT}" "${BUNDLE_ID}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleExecutable</key><string>ConnectRender</string>
<key>CFBundleName</key><string>ConnectRender</string>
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
  checks/Shared/IsolatedRun.swift checks/Shared/ScratchDefaults.swift \
  checks/ConnectUI/Render.swift checks/OffscreenRender/Snapshot.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/ConnectRender"
# One run per group: the shared account cannot go back to no key once it holds one.
for GROUP in disconnected connected refused; do
  SRTFLOW_CONNECT_RENDER_OUT="${OUT_DIR}" SRTFLOW_CONNECT_RENDER_GROUP="${GROUP}" \
  SRTFLOW_SMOKE_SCRIPT="${ROOT}/isolated" SRTFLOW_SMOKE_MUTE=1 \
  python3 - "${APP}/Contents/MacOS/ConnectRender" <<'PYTHON'
import subprocess
import sys
subprocess.run([sys.argv[1]], timeout=300, check=True)
PYTHON
done
