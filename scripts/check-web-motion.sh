#!/usr/bin/env bash
# The web-motion renderer (docs/architecture/web-motion-renderer.md): builds the helper skycut-web-motion, compiles
# SkyCut's side of it (the render API, the helper runner, the memory watch, the teardown) with the checks in
# checks/WebMotion/, and renders normal and hostile pages through them:
#   - the page clock takeover itself (production script in a WKWebView: timers, rAF, Date, seeded randomness, CSS);
#   - normal pages pass the six page checks, two renders are pixel-identical, the movie is tagged premultiplied;
#   - alpha: known values in the decoded movie, fast and public paths agree, a broken fast path switches by itself;
#   - formats: opaque pages are HEVC with every frame whole, see-through ones ProRes 4444 with alpha from the first frame on (also when
#     they turn see-through late), the 10-bit colours are exact, a missing / failing / stuck HEVC encoder never costs a render;
#   - backing scale: views given a Retina, a 1x or mixed scales (injected) draw the same frames, never a refusal;
#   - scroll bars: a page larger than its frame draws the same on a Mac that always shows them, and no frame has them;
#   - the secure origin a webgpu attempt loads at, proven by the calibration run under the lock (and refused where it isn't), with the
#     reach and hostile pages loaded there, also on a runner without WebGPU;
#     WebGPU drawn through the OffscreenCanvas pattern on every frame (what needs an adapter fails without one, unless
#     SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1 says the runner has none); the ladder's methods, injected capability failures,
#     WebGPU switched off (docs/plans/2026-12-18-code-shots.md, section 8);
#   - a code shot's moments, read at load; part of a shot drawn with a new page and joined by passthrough to the kept frames
#     (kept byte for byte, seams drawn and decoded, refusals), and a composite drawn again from its recipe;
#   - hostile pages: endless loops (frame, load), page error, kept state, no motion.frame, a huge canvas;
#   - nothing reaches outside: a local TCP + UDP listener sees no connection or datagram, no file is read, no permission;
#   - memory: a hog is killed at its budget, injected "out of memory" kills, the backstops stop a helper with no limits;
#   - this program (standing in for SkyCut) keeps its main thread beating throughout.
# Needs a logged-in macOS session (WebKit), as on CI's runners and the user's Mac; no window opens.
#
# Usage: scripts/check-local.sh web-motion
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# Rosetta terminals need an explicit arm64 (docs/build/build-and-packaging.md).
ARCH_FLAG="--arch arm64"
TRIPLE="arm64-apple-macosx15.0"

echo "==> swift build ${ARCH_FLAG} --product skycut-web-motion (the helper and its kit), --target SrtFlowCore"
# SwiftPM prints compile errors on stdout: quiet on success, the full output on failure.
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --product skycut-web-motion 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowCore 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build ${ARCH_FLAG} --show-bin-path)"

OUT="$(mktemp -d)/webmotioncheck"
trap 'rm -rf "$(dirname "${OUT}")"' EXIT

echo "==> compile the check"
xcrun swiftc \
  -target "${TRIPLE}" \
  -wmo \
  -I "${BUILD_DIR}/Modules" \
  -o "${OUT}" \
  Sources/SrtFlow/WebMotion/WebMotionRenderer.swift \
  Sources/SrtFlow/WebMotion/WebMotionCacheFiles.swift \
  Sources/SrtFlow/WebMotion/WebMotionHelperProcess.swift \
  Sources/SrtFlow/WebMotion/WebMotionMemoryWatch.swift \
  Sources/SrtFlow/WebMotion/WebMotionProcessTeardown.swift \
  Sources/SrtFlow/Quarantine.swift \
  Sources/SrtFlow/MediaProbe.swift \
  Sources/SrtFlow/OptimizedMedia/MediaKeyframeProbe.swift \
  Sources/SrtFlow/MediaReadQueue.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlowWebMotion/PageClock.swift \
  Sources/SrtFlowWebMotion/PageClockGPU.swift \
  Sources/SrtFlowWebMotion/PageProcessTracker.swift \
  checks/WebMotion/*.swift \
  "${BUILD_DIR}"/SrtFlowCore.build/*.o \
  "${BUILD_DIR}"/SrtFlowShared.build/*.o \
  "${BUILD_DIR}"/SrtFlowWebMotionKit.build/*.o

# 425 and 440 s on GitHub's runners, 153 s on an M1 (2026-12-19): the bound leaves room for a slower runner.
echo "==> run (bounded: a hang is a failure after 900 s, not a stuck check)"
# This run's own copy of the helper, as check-motion-placement.sh does: a run past its bound stops the processes started from
# the helper's path, so that path is this run's alone, never another run's helper or one started by hand from .build.
cp "${BUILD_DIR}/skycut-web-motion" "$(dirname "${OUT}")/skycut-web-motion"
SRTFLOW_WEB_MOTION_HELPER="$(dirname "${OUT}")/skycut-web-motion" perl -e 'alarm shift; exec @ARGV' 900 "${OUT}"
