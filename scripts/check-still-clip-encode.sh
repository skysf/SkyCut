#!/usr/bin/env bash
# 图片转静帧的**真实产物**回归：拿 `StillImageClipFactory.conversionArguments()`
# 的生产参数真跑 ffmpeg，量帧数 / 时长 / 尺寸政策 / 静不静 / 多帧输入截断 /
# **图只解一次、缩一次**（数 ffmpeg 报的解码次数；多出来那 119 帧的耗时和同一次运行里产物尺寸的小图比，
# 不和写死的秒数、也不和「一次解码」比 —— 见 checks/StillClipEncode/DecodeOnce.swift）。
#
# 用法：
#   scripts/check-still-clip-encode.sh
#   SRTFLOW_FFMPEG=/path/to/ffmpeg scripts/check-still-clip-encode.sh
#
# 与 check-project-file.sh 的分工：那个守「工程存盘/重转时政策反推得对」，
# 全是纯值函数，一次 ffmpeg 都不跑 —— 命令写慢了、动图开不了文件，它都发现不了。
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# Rosetta 终端下必须显式指定 arm64（见 docs/build/）。
ARCH_FLAG="--arch arm64"
TRIPLE="arm64-apple-macosx15.0"

echo "==> swift build ${ARCH_FLAG} --target SrtFlowCore（拿 SrtFlowCore 的模块和目标文件）"
# SwiftPM 的编译诊断走 stdout：静默成功可以，失败必须倾倒完整输出
#（>/dev/null 会把编译错误吞成无字天书，见 docs/bugfixes/ 2026-08-08 CI 首跑案例）。
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowCore 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build ${ARCH_FLAG} --show-bin-path)"

OUT="$(mktemp -d)/stillclipcheck"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

echo "==> 编译自检二进制"
xcrun swiftc \
  -target "$TRIPLE" \
  -wmo \
  -I "$BUILD_DIR/Modules" \
  -o "$OUT" \
  Sources/SrtFlow/StillImageClipFactory.swift \
  Sources/SrtFlow/FFmpegQuitStop.swift \
  Sources/SrtFlow/StillFrameSharing.swift \
  Sources/SrtFlow/StillMovieLayout.swift \
  Sources/SrtFlow/StillCacheSweep.swift \
  Sources/SrtFlow/StillAlphaNaming.swift \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlow/MediaProbe.swift \
  Sources/SrtFlow/OptimizedMedia/MediaKeyframeProbe.swift \
  Sources/SrtFlow/MediaReadQueue.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  checks/StillClipEncode/main.swift \
  checks/StillClipEncode/Alpha.swift \
  checks/StillClipEncode/DecodeOnce.swift \
  checks/StillClipEncode/SharedFrame.swift \
  checks/StillClipEncode/CacheSweep.swift \
  "$BUILD_DIR"/SrtFlowCore.build/*.o

echo "==> 运行"
SRTFLOW_FFMPEG="${SRTFLOW_FFMPEG:-$(pwd)/vendor/ffmpeg}" "$OUT"
