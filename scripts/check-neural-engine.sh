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
  checks/NeuralEngine/ReportChecks.swift checks/NeuralEngine/MonitorChecks.swift \
  @"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList" -o "${APP}/Contents/MacOS/NeuralEngineCheck"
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
