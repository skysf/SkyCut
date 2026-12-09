#!/usr/bin/env bash
# **预览上的字幕和烧出来的一样大**（2026-09-29）。
#
# 同一个字号，烧录用的 libass 把它当行高（字体 OS/2 的 usWinAscent + usWinDescent 撑满字号），预览用的 CoreText 把它当
# em，以前预览一直比成片大 15%–40%（Helvetica 85%、中文回退到苹方 71%）。现在预览按每段字实际用到的字体缩
# （SubtitleFontScale）。这里拿预览那个视图离屏渲一张，再照导出那条路（BurnInWorkspace + 同一个 subtitles 滤镜）真烧一帧，
# 量字的高和宽：几种字体、字体里没有的字按回退的那一款（Helvetica 里的中文：本机回退到苹方，CI 没下载苹方就两边一起换冬青黑体；
# 韩文回退到 Apple SD Gothic Neo）、默认样式的粗体、逐词高亮放大。
# 案例：docs/bugfixes/2026-09-29-subtitle-preview-bigger-than-burn.md
#
# 还量**位置**（checks/SubtitleBurnSize/PositionChecks.swift）：libass 的行框（一行多高、基线在行里哪儿）用字体 OS/2 的 win 量度，
# CoreText 用 hhea，两套量度不同的字体（Helvetica、Hiragino Sans GB、宋体）预览和成片的竖向位置、两行的行距原来对不上；
# 对每一种对齐、一行 / 两行、英文 / 中英混排，量两边字的外框上下沿差多少。
# 案例：docs/bugfixes/2026-09-29-subtitle-preview-line-box-differs-from-libass.md
#
# 还量**折行点**（checks/SubtitleBurnSize/WrapChecks.swift，2026-10-15）：一句放不进一行的字幕，以前预览让 SwiftUI 贪心折（第一行填满）、
# 成片是 libass 的 WrapStyle 0（两行摊匀），同一句字折在两处。现在折行点只有 SubtitleLineWrap 一份（照 libass 的算法 port），预览照它画，
# 烧录把它写成 \N、不让 libass 自己折（它只在空格处折，没有空格的中文以前整行溢出；现在中日文在字之间折、标点避头尾）。
# 这里对几种句子（两行 / 三行 / 五行、中英混排、很长的单词、布局覆盖、9:16、左 / 右对齐、逐词高亮放大、两个空格、带换行、没有空格的中文、
# 带标点的中文、中英文连着写、中文 + 高亮、带空格的韩文）预览离屏渲一张、真烧一帧，按墨迹切成几行，比行数和每一行的左右沿；日文只钉纯算的规矩
#（没下载苹方的机器上假名的回退字体预览比成片宽 2.5%，是字的大小那一头的事、另案）。
# 案例：docs/bugfixes/2026-10-15-subtitle-preview-wraps-greedily.md、docs/bugfixes/2026-10-15-chinese-subtitles-overflow-without-spaces.md
#
# 还量**阴影**（checks/SubtitleBurnSize/ShadowChecks.swift，2026-09-29 验收第二轮）：字幕样式的 shadow 之前只测了数值，没有测真画出来
# 的像素。中灰底上白字，预览和成片各量白字右下多出来的暗处 —— 偏了多少、最黑的一点有多黑（ASS 的透明度是反的，写反了会差一截），
# 有描边时阴影要伸到描边外面。
#
# 用法：
#   scripts/check-subtitle-burn-size.sh
#
# 需要 ffmpeg（带 libass）：vendor/ffmpeg，或者 SRTFLOW_FFMPEG 指的那个。
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# Rosetta 终端下必须显式指定 arm64，否则会去编 x86_64（见 docs/build/）。
ARCH_FLAG="--arch arm64"
TRIPLE="arm64-apple-macosx15.0"

echo "==> swift build ${ARCH_FLAG} --target SrtFlowCore"
# SwiftPM 的编译诊断走 stdout：静默成功可以，失败必须倾倒完整输出。
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowCore 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build ${ARCH_FLAG} --show-bin-path)"

OUT="$(mktemp -d)/burnsize"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

echo "==> 编译自检二进制"
xcrun swiftc \
  -target "$TRIPLE" \
  -I "$BUILD_DIR/Modules" \
  -o "$OUT" \
  Sources/SrtFlow/BurnInSubtitleOverlay.swift \
  Sources/SrtFlow/SubtitleFontScale.swift \
  Sources/SrtFlow/SubtitleLineMetrics.swift \
  Sources/SrtFlow/SubtitleLineWrap.swift \
  Sources/SrtFlow/SubtitleCJKRows.swift \
  Sources/SrtFlow/SubtitleLineBoxes.swift \
  Sources/SrtFlow/SubtitleFrameGeometry.swift \
  Sources/SrtFlow/SubtitleFallbackFont.swift \
  Sources/SrtFlow/BurnInWorkspace.swift \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlow/MediaFormatting.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  Sources/SrtFlow/FontCatalog.swift \
  Sources/SrtFlow/SubtitleFont.swift \
  Sources/SrtFlow/FontFamilyNames.swift \
  Sources/SrtFlow/FontCmapSanity.swift \
  checks/SubtitleBurnSize/CmapSanityChecks.swift \
  checks/SubtitleBurnSize/ShadowChecks.swift \
  checks/SubtitleBurnSize/PositionChecks.swift \
  checks/SubtitleBurnSize/WrapChecks.swift \
  checks/SubtitleBurnSize/main.swift \
  "$BUILD_DIR"/SrtFlowCore.build/*.o

echo "==> 运行"
SRTFLOW_FFMPEG="${SRTFLOW_FFMPEG:-$(pwd)/vendor/ffmpeg}" "$OUT"
