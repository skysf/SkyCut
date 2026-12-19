#!/usr/bin/env bash
# **提示面板落点的真实回归**。
#
# 拿真实的 `InstantTooltipController.show(label:shortcut:from:)`（生产路径本身）
# 对一个已知位置的锚点弹提示，量面板真实落在哪 —— 重点是**摆好之后跑一轮排版，
# 面板不许自己改尺寸或挪位置**。
#
# 由来（docs/bugfixes/2026-08-12-instant-tooltip-first-show-far-off.md）：
# NSHostingView 直接当 contentView 时会把自己的尺寸约束灌成窗口的 contentMinSize
# （一条 24pt 的提示报出 min 高度 332），面板随后被撑高，气泡垂直居中 ——
# 用户看到的是「提示第一次弹在很远的地方」。
#
# 还量面板的浅 / 深（第 5 段）：系统深色 + 森林色时面板必须是浅色，不然深色材质上是森林色的深字
#（docs/bugfixes/2026-11-11-tooltip-dark-on-dark-in-forest-theme.md）。只改这个进程的外观，不碰系统设置。
#
# 用法：
#   scripts/check-instant-tooltip-panel.sh
#
# Requires a window server for real windows and a nonactivating panel in an accessory process.
# The panel stays transparent and the check calls the production controller without using the pointer.
set -euo pipefail
cd "$(dirname "$0")/.."

# Rosetta 终端下必须显式指定 arm64，否则会去编 x86_64（见 docs/build/）。
TRIPLE="arm64-apple-macosx15.0"

OUT="$(mktemp -d)/tooltippanel"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

echo "==> 编译自检二进制"
# SwiftPM/swiftc 的诊断走 stdout：静默成功可以，失败必须倾倒完整输出
#（>/dev/null 会把编译错误吞成无字天书，见 docs/bugfixes/ 2026-08-08 CI 首跑案例）。
xcrun swiftc \
  -target "$TRIPLE" \
  -o "$OUT" \
  Sources/SrtFlow/InstantTooltip.swift \
  Sources/SrtFlow/InstantTooltipParts.swift \
  Sources/SrtFlow/MarkerTooltipLayout.swift \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  checks/InstantTooltipPanel/main.swift

echo "==> 运行"
# 第 5 段要切主题：开着 PerfCounters 时主题 Store 不读写偏好（AppThemeAppearance.swift），
# 切来切去不会在 ~/Library/Preferences 里留下这个自检的文件，也读不到上一次留下的主题。
SRTFLOW_SMOKE_SCRIPT=check-instant-tooltip-panel "$OUT"
