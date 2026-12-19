#!/bin/bash
# 主题的偏好与生产色表；不启动 App，不依赖图形会话，也不写用户的正式设置。
set -euo pipefail
. "$(dirname "$0")/native-arch.sh"
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp/}srtflow-theme.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
xcrun swiftc -parse-as-library -target arm64-apple-macosx15.0 -wmo \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/InstantTooltip.swift \
  Sources/SrtFlow/InstantTooltipParts.swift \
  Sources/SrtFlow/MarkerTooltipLayout.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  Sources/SrtFlow/TimelineMagnetSymbol.swift \
  Sources/SrtFlow/StateMarks.swift \
  Sources/SrtFlow/SubtitleIndexColumn.swift \
  checks/Shared/ScratchDefaults.swift \
  checks/AppTheme/main.swift \
  checks/AppTheme/StateRuleChecks.swift \
  checks/AppTheme/StateViewChecks.swift \
  checks/AppTheme/MarkerTooltipChecks.swift \
  -o "${WORK}/check-app-theme"
# With counters on, the shared theme store keeps nothing on disk (AppThemeStore.shared): the view checks switch themes
# without writing the login user's preferences.
SRTFLOW_BENCH_OUT="${WORK}/unused-bench-output" "${WORK}/check-app-theme"
