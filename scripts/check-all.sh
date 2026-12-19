#!/usr/bin/env bash
# 全部自检的聚合入口：一条命令跑完 SrtFlowCoreChecks + 所有 check 脚本 + 扫描守卫。
# 任何一项红 → 整体退出码非 0；单项失败不中断，一次跑完看全貌。
#
# CI 在每个 PR 上全跑这个脚本（.github/workflows/checks.yml），只是按下面的 `shard` 分成几组，
# 分到几台 runner 上并行跑（仓库是公开的，macOS runner 免费；分组的理由和实测见
# docs/build/build-and-packaging.md「CI」一节），绿了才合。本地改完代码跑 scripts/check-local.sh
# <和改动直接相关的检查> 就行（2026-11-04 用户定：本地全跑满载十几到三十分钟、笔记本烫；每一项照样在 CI 上跑，
# 步骤一样不少）。想在本地全跑也可以，入口还是这一个。
# The editor GUI E2E check uses the runner's graphical session. Manual steps live in docs/testing/gui-smoke-testing.md.
#
# 用法：
#   scripts/check-all.sh                     # 全部（本地也能这么跑，不再要求）
#   scripts/check-all.sh --shard 2 --of 5    # 只跑第 2 组（CI 用；--of 必须等于下面声明的组数）
#   SRTFLOW_FFMPEG=/path/to/ffmpeg scripts/check-all.sh   # 用别处的 ffmpeg
set -euo pipefail
# 在 Rosetta 下被起来的就换成原生 arm64 重跑自己（下面每一项都跟着原生跑），见 scripts/native-arch.sh。
. "$(dirname "$0")/native-arch.sh"
# 下面要回头读本文件里声明的分组；先记下绝对路径（cd 之后相对的 $0 可能就不对了）。
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

SHARD=""
SHARD_TOTAL=""
while [ $# -gt 0 ]; do
  case "$1" in
    --shard) SHARD="${2:-}"; shift 2 ;;
    --of) SHARD_TOTAL="${2:-}"; shift 2 ;;
    *) echo "✗ 不认识的参数：$1（用法见文件开头）" >&2; exit 2 ;;
  esac
done

# 分组数必须和 CI 的 matrix 一致：这里多声明了一组、CI 没跟上，那一组的检查在 CI 上就
# 一次都不跑 —— 而且是绿的。所以 CI 传进来的组数（--of）和本文件声明的组对不上就直接红。
if [ -n "${SHARD}${SHARD_TOTAL}" ]; then
  # grep 一行都没匹配到时退出码是 1，pipefail 会让这条赋值直接把脚本静默杀掉，所以兜 || true。
  DECLARED="$({ grep -E '^shard [0-9]+$' "${SELF}" || true; } | awk '{ print $2 }' | LC_ALL=C sort -n | tr '\n' ' ')"
  EXPECTED="$(seq 1 "${SHARD_TOTAL:-0}" | tr '\n' ' ')"
  if [ -z "${SHARD}" ] || [ -z "${SHARD_TOTAL}" ] || [ "${DECLARED}" != "${EXPECTED}" ] \
    || [ "${SHARD}" -lt 1 ] || [ "${SHARD}" -gt "${SHARD_TOTAL}" ]; then
    echo "✗ 分组对不上：要跑第 ${SHARD:-?} 组（共 ${SHARD_TOTAL:-?} 组），本文件声明的组是 ${DECLARED:-（没有）}。" >&2
    echo "  改了分组就同步改 .github/workflows/checks.yml 的 matrix（反之亦然）。" >&2
    exit 1
  fi
fi

# 需要真跑 ffmpeg 的自检**不允许静默跳过**（跳过 = 假绿），没有就明确失败。
FFMPEG_BIN="${SRTFLOW_FFMPEG:-$(pwd)/vendor/ffmpeg}"
if [ ! -x "${FFMPEG_BIN}" ]; then
  echo "✗ 找不到可执行的 ffmpeg：${FFMPEG_BIN}" >&2
  echo "  先运行 scripts/vendor-ffmpeg.sh，或用 SRTFLOW_FFMPEG= 指定一份。" >&2
  exit 1
fi
export SRTFLOW_FFMPEG="${FFMPEG_BIN}"

# Staged check apps hand their UserDefaults domains to the end of the run, which deletes them after one wait for cfprefsd
# (scripts/test-defaults-cleanup.sh, docs/bugfixes/2026-11-19-check-defaults-leftovers.md). CI's runner starts with no
# SkyCut preferences in its home, so one there after the run is a check's leak: compared at the end.
. scripts/test-defaults-cleanup.sh
PREFERENCES_BEFORE="$(test_defaults_snapshot)"
test_defaults_collect
trap test_defaults_remove_collected EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

PASS=0
FAIL=0
FAILED_NAMES=""
CURRENT_SHARD=1

# 下面的检查归第几组（只在 CI 用 --shard 时起作用；本地全跑）。
shard() {
  CURRENT_SHARD="$1"
}

run_check() {
  local name="$1"
  shift
  if [ -n "${SHARD}" ] && [ "${CURRENT_SHARD}" != "${SHARD}" ]; then return 0; fi
  # shell 写的检查一律交给 macOS 自带的 /bin/bash（3.2）跑：CI 上 `env bash` 找到的就是它，
  # 本机 PATH 上常常是 Homebrew 的 5.x。两个版本的解析宽严不一样，只在本机跑 5.x 就会
  # 「本机全绿、CI 当场红」（2026-09-23 blocking-media-reads 首跑，见
  # docs/bugfixes/2026-08-06-build-version-and-shell-traps.md 陷阱 5）。
  if [[ "$1" == *.sh ]]; then set -- /bin/bash "$@"; fi
  echo ""
  echo "━━━ ${name} ━━━"
  local started ended
  started="$(date +%s)"
  if "$@"; then
    ended="$(date +%s)"
    echo "✓ ${name}（$((ended - started))s）"
    PASS=$((PASS + 1))
  else
    ended="$(date +%s)"
    echo "✗ ${name} 失败（$((ended - started))s）" >&2
    FAIL=$((FAIL + 1))
    FAILED_NAMES="${FAILED_NAMES} ${name}"
  fi
}

# Shards are balanced by each check's time on CI (measurements and how to rebalance: docs/build/build-and-packaging.md
# "CI"). Every shard restores the same full-App build cache (.github/workflows/checks.yml), so a check that links the
# full App can run in any shard. Keep those in shards 1-3, which build the App anyway: in shard 4 or 5 a single one adds
# an App build of one to four minutes. Shard 1 is the graphical shard. CI builds the App there in its own step and runs
# the playback start benchmark before this shard's checks and the preview perf ratchet after them, so shard 1 stays
# light (about 13 minutes) and re-running a timing flake stays cheap. Put a new check in the emptiest other shard.
# checks/check-all-shards.sh pins this. Faster checks run first within a shard. Rosetta terminals must pass
# --arch arm64 (docs/build/); each script does that itself.

# ---- Shard 1: the graphical shard (CI: Build app, playback start benchmark, these checks, preview perf ratchet) ----
shard 1
run_check "build（完整 App 编得过）" swiftpm build --arch arm64
run_check "temporary-pointers (the build's diagnostics: no pointer outlives the call it was made for)" scripts/check-temporary-pointers.sh
run_check "e2e-gui (editor folder, Versions and motion controls)" scripts/check-e2e-gui.sh
run_check "look-jobs (slow looks become jobs: the router's lines, queued / running / cancel, two sessions' parallel 12-frame looks)" scripts/check-look-jobs.sh
run_check "export-profile（实际阶段计时、审阅预设、排队/取消与 PNG 仅解码一次）" scripts/check-export-profile.sh
run_check "e2e (real MCP bridge, synthetic reference cut and reviewed export measurements)" scripts/check-e2e.sh

# ---- Shard 2: full-App checks ----
shard 2
run_check "translation-preflight（翻译配对预检）" scripts/check-translation-preflight.sh
run_check "upscale（视频 upscale 的任务：范围、Sky Studio 的档位和上限、起名、封回原声、真裁一段、流水线对着假 Sky Studio 走全程）" scripts/check-upscale.sh
run_check "player-clock（悬停 peek 状态机）" scripts/check-player-clock.sh
run_check "project-versions (saved versions around AI rounds: one step back to the start, nothing saved when nothing changed, pruning, two projects)" scripts/check-project-versions.sh
run_check "voiceover-sync（按实际旁白时长同步全部映射，一次撤销且不重复联动）" scripts/check-voiceover-sync.sh
run_check "project-saves (the project file written off the main thread: a slow, stuck or failing drive; switching, Save As, Quit)" scripts/check-project-saves.sh
run_check "edit-receipt (the receipt's App side: snapshots of real timelines, hashes, the word store and its Save As carry, the baseline, get_timeline changes=true through the router)" scripts/check-edit-receipt.sh
run_check "screen-recording-feedback (completion notices, late Stop and session receipts)" scripts/check-screen-recording-feedback.sh
run_check "region-framing（源矩形取景的 look / 预览 / 生产导出）" scripts/check-region-framing.sh
run_check "parameter-limits（参数边界、实际生效值与素材加载重试）" scripts/check-parameter-limits.sh
run_check "voice-recovery（旁白第二批本地失败后恢复，已有音频不重新生成，不重复入轨 / 字幕）" scripts/check-voice-recovery.sh
run_check "video-inspection（成片疑点、真实混音/画面/字幕与试听证据）" scripts/check-video-inspection.sh
run_check "neural-engine (SkyCut never waits on the Neural Engine: the state rules, NeuralWork's deadlines and slots, the bug's reverse tests, the restart against a recorder, the AI's request)" scripts/check-neural-engine.sh

# ---- Shard 3: motion placement, the longest check (20 to 25 minutes on CI, 2026-12-19), and two quick ones ----
shard 3
run_check "cloud-media（共用每日额度、按天账与任务阶段）" scripts/check-cloud-media.sh
run_check "timeline-snap（拖动吸附与对齐线）" scripts/check-timeline-snap.sh
run_check "motion-placement (stored web pages: real renders, approval modes, same-clip edits, undo and cache recovery)" scripts/check-motion-placement.sh

# ---- 第 4 组 ----
shard 4
# 扫描守卫（接线类）：秒级、不编译、不要 App，放在本组最前（最慢的 check-script-source-lists 殿后）。
run_check "export-audio-single-pipeline（扫描守卫：成片的声音就是预览那份混音）" checks/export-audio-single-pipeline.sh
run_check "export-watermark-wiring（扫描守卫：加不加水印只问 WatermarkPolicy、叠在烧字幕之后缩小之前）" checks/export-watermark-wiring.sh
run_check "web-motion-wiring (scan guard: helper packaged and signed in order, pages only in the helper, every page locked)" checks/web-motion-wiring.sh
run_check "film-production-wiring (authoring, authority and metadata-only evaluation)" checks/film-production-wiring.sh
run_check "timeline-drag-wiring（扫描守卫）" checks/timeline-drag-wiring.sh
run_check "timeline-clipboard-wiring（扫描守卫：复制粘贴的接线、落点鼠标优先）" checks/timeline-clipboard-wiring.sh
run_check "instant-tooltip-wiring（扫描守卫）" checks/instant-tooltip-wiring.sh
run_check "transition-handles-wiring（扫描守卫）" checks/transition-handles-wiring.sh
run_check "subtitle-editing-wiring（扫描守卫）" checks/subtitle-editing-wiring.sh
run_check "inspector-live-binding（扫描守卫）" checks/inspector-live-binding-wiring.sh
run_check "inspector-fits-width（扫描守卫：检查器里的 Picker 不许锁死宽度）" checks/inspector-fits-width.sh
run_check "presented-views-app-language（扫描守卫：sheet / popover 套应用内语言）" checks/presented-views-app-language.sh
run_check "encode-settings-memory（扫描守卫：压缩 / 烧录记住的设置在队列创建时读回来）" checks/encode-settings-memory.sh
run_check "project-file-wiring（扫描守卫：工程存盘 / 选择 / 隐藏 / 导出这批合同的生产接线）" checks/project-file-wiring.sh
run_check "file-io-off-main-wiring (scan: export folders, the AI's export folders, project saves and every open / save window never wait on the main thread)" checks/file-io-off-main-wiring.sh
run_check "project-versions-wiring (scan guard: router hook, undo version=, the round's save points, one-step restore, one writer)" checks/project-versions-wiring.sh
run_check "open-projects-wiring（扫描守卫：工程不再是单例、撤销不退到键窗口、代号全 App 不重号）" checks/open-projects-wiring.sh
run_check "legacy-generation（扫描守卫：旧 fal 退役、共用媒体接线）" bash checks/no-legacy-generation.sh
run_check "ai-work-queue-wiring（扫描守卫：导出 / 转写 / 翻译 AI 起的排队、取消先从队里拿、get_job 报排队位置）" checks/ai-work-queue-wiring.sh
run_check "ai-keep-awake（扫描守卫：AI 的工具调用和任务领不降速的那一份、领和还成对，活动断言只在两处开关）" checks/ai-keep-awake.sh
run_check "screen-recording-ai-wiring（扫描守卫：AI 录屏不开系统选择窗口、不覆盖、入轨包 step、录制中不摆窗口、丢弃先问）" checks/screen-recording-ai-wiring.sh
run_check "preview-perf-wiring（扫描守卫：预览性能计数接满）" checks/preview-perf-wiring.sh
run_check "playback-start-wiring (Play stays off the rebuild and blocking media paths)" checks/playback-start-wiring.sh
run_check "optimized-media-wiring（扫描守卫：优化媒体只换预览、成片永远原片、停着才换）" checks/optimized-media-wiring.sh
run_check "player-time-no-sync-read（扫描守卫：不许同步问播放器要时间、Now Playing 关着）" checks/player-time-no-sync-read.sh
run_check "audio-engine-idle-wiring（扫描守卫：预览的音频引擎不是一直开着的 —— 空闲停图、用户回来先起、换工程收引擎、片尾停主时钟）" checks/audio-engine-idle-wiring.sh
run_check "workbench-settings（扫描守卫：单排工作台、统一设置、MCP 共用 Store）" checks/workbench-settings-wiring.sh
run_check "app-theme-wiring (presentation roots, settings, timeline colors and MCP)" checks/app-theme-wiring.sh
run_check "sky-studio-wiring（扫描守卫：Sky Studio 的地址、机器号、钥匙串、照授权拦和任务只在该在的地方）" checks/sky-studio-wiring.sh
run_check "cloud-task-projects（扫描守卫：生成任务带工程归属，卡片和 MCP 共用分组）" checks/cloud-task-projects.sh
run_check "region-framing-wiring（扫描守卫：源矩形取景接进现有编辑 / 批量和原生渲染）" checks/region-framing-wiring.sh
run_check "voiceover-sync-wiring（扫描守卫：旁白同步复用生产路径、只有一处提交）" checks/voiceover-sync-wiring.sh
run_check "neural-engine-wiring (scan guard: Neural Engine work only through NeuralWork, one report, administrator rights only in the restart)" checks/neural-engine-wiring.sh
run_check "shared-module-imports (scan guard: the shared module SrtFlowShared imports Foundation only, asks no platform, has no dependencies)" checks/shared-module-imports.sh
run_check "shared-module-imports-self-test (each planted violation red, the clean copy green)" checks/shared-module-imports.sh --self-test
run_check "check-script-source-lists（扫描守卫）" checks/check-script-source-lists.sh
# The shared module alone (SwiftPM builds only it and its checks, not the App): seconds.
run_check "SrtFlowSharedChecks (the shared module: snapshots, runs and matching, pairs, words, cuts, the receipt and its two-hour budget)" swiftpm run --arch arm64 SrtFlowSharedChecks
# 小包上真走一遍 CI 的 .build 缓存：改过的文件（时间拨早了）照样重编、新 checkout 按内容设时间放回 .build 重编 0 样。
run_check "ci-build-cache（.build 缓存不拿旧目标文件测新代码，也真省得下编译）" scripts/check-ci-build-cache.sh
run_check "waveform（波形多级峰值：声道 / 尖峰 / 跨块 / 5.1 / 很多文件同时读）" scripts/check-waveform.sh
run_check "app-theme (defaults, preferences, palettes and native symbols)" scripts/check-app-theme.sh
run_check "project-file（工程存盘/重链接）" scripts/check-project-file.sh
run_check "filters（调色：LUT 数学 + 预览与成片逐像素）" scripts/check-filters.sh
run_check "mcp（AI 接口：两代客户端的协议、改时间线的规则、客户端配置、词表对账）" scripts/check-mcp.sh
run_check "audio-engine（音频引擎：同一条时间线，引擎离线渲染 vs 纯 Swift 的 oracle 混音器逐窗口对账）" scripts/check-audio-engine.sh
# 这一条要按真实时间喂 5 秒采样（fragment 必须真的冲出去），所以慢。
run_check "screen-recording-writer（录屏产物盖到 T1）" scripts/check-screen-recording-writer.sh
run_check "preview-composition（预览合成真取帧）" scripts/check-preview-composition.sh
run_check "mix-layers（按层量混音：频段 / 帧 / 响度的 oracle、和导出逐位对账、单声道人声 = 成片）" scripts/check-mix-layers.sh
run_check "sky-studio（Sky Studio 账号：Key 的整理、机器号、/me 怎么读、假 URLSession 上的请求和错误、此刻的授权与什么时候再问、照授权拦；生成和 upscale 的任务接口、积分的每日上限）" scripts/check-sky-studio.sh
# Renders real pages with WebKit in the helper (about seven minutes on CI, 2026-12-19): needs a logged-in session, which CI's runners have.
run_check "web-motion (the web-motion renderer: page clock, nothing leaves a page, alpha, hostile pages, memory kills, identical renders)" scripts/check-web-motion.sh
run_check "audio-fade（渐入渐出 / 音量曲线 / 推子的真实包络 + 音量钉点不变量）" scripts/check-audio-fade.sh

# ---- 第 5 组 ----
shard 5
run_check "dmg-packaging (fixed Finder layout, Retina background and no readme)" checks/dmg-packaging.sh
run_check "dmg (build and mount the production installer fixture)" scripts/check-dmg.sh
# 扫描守卫（通用类）和几项不要 App 的纯值检查：秒级到十几秒，放在本组最前。
run_check "no-hardcoded-fps（扫描守卫）" checks/no-hardcoded-fps.sh
run_check "no-swallowed-build-output（扫描守卫）" checks/no-swallowed-build-output.sh
run_check "client-config-backup（扫描守卫：连接 AI 客户端时配置的备份和原文件同样的权限）" checks/client-config-backup.sh
run_check "ci-build-cache-key（扫描守卫：CI 的 .build 缓存 key 带检出目录，仓库改名后不捡旧目录编的缓存）" checks/ci-build-cache-key.sh
run_check "ci-docs-only（CI 的「只改了文档」快速通道只在真的只改了文档时走，重活都看判断的结论）" checks/ci-docs-only.sh
run_check "ci-verified-tree（合并之后 main 上那一轮只在树已经原样验过时才不跑检查）" checks/ci-verified-tree.sh
run_check "native-local-checks（扫描守卫：本地跑检查的入口都换成原生 arm64、起检查用 /bin/bash）" checks/native-local-checks.sh
run_check "release-signing（扫描守卫：发布版用固定签名身份签、录屏的旧授权记录 App 自己删）" checks/release-signing.sh
run_check "app-update-wiring (scan guard: one feed address, the atomic swap only, wired at start / quit / menu / Settings / toolbars, no network in the check)" checks/app-update-wiring.sh
run_check "product-name（扫描守卫：看得见的名字是 SkyCut，bundle id、数据文件夹、钥匙串、通道这些身份沿用 SrtFlow）" checks/product-name.sh
run_check "shell-var-boundary（扫描守卫）" checks/shell-var-boundary.sh
run_check "shell-pipe-grep-q（扫描守卫）" checks/shell-pipe-grep-q.sh
run_check "shell-brace-in-nested-quotes（扫描守卫：命令替换里带花括号和逗号的双引号串会被 bash 3.2 拆开）" checks/shell-brace-in-nested-quotes.sh
run_check "shell-syntax (scan guard: every shell script parses under /bin/bash 3.2; no lone apostrophe in the word of a parameter expansion)" checks/shell-syntax.sh
run_check "exported-types-declared（扫描守卫）" checks/exported-types-declared.sh
run_check "hover-pointer-style（扫描守卫）" checks/hover-pointer-style.sh
run_check "hit-shape-before-offset（扫描守卫：可点范围写在 .offset 之前）" checks/hit-shape-before-offset.sh
run_check "preference-reduce-keeps-value（扫描守卫：量出来的尺寸不许被默认值盖掉）" checks/preference-reduce-keeps-value.sh
run_check "list-section-not-equatable（扫描守卫：List 里带 Section 的视图不许套 .equatable()）" checks/list-section-not-equatable.sh
run_check "blocking-media-reads（扫描守卫）" checks/blocking-media-reads.sh
run_check "docs-index-drift（扫描守卫）" checks/docs-index-drift.sh
# 这条守卫被绕过三轮，所以它自带一份负例：在最小副本上一个场景一个场景跑，该红的红在对的那一条上、该绿的绿（约 20 秒，不编译）。
run_check "docs-index-drift-self-test（文档索引守卫的自测：一百多种写法，该红的红、该绿的绿）" checks/docs-index-drift.sh --self-test
run_check "report-evidence-no-local-paths（扫描守卫：实测证据里没有本机的绝对路径）" checks/report-evidence-no-local-paths.sh
run_check "sfx-catalog（扫描守卫：音效目录 id 连号不改、tag 在词表里）" checks/sfx-catalog.sh
run_check "source-file-size（扫描守卫：代码文件行数上限，老文件只许降）" checks/source-file-size.sh
run_check "copy-project-guard（冒烟拷工程不整夹拷「下载」这类大文件夹，真跑脚本）" checks/copy-project-guard.sh
run_check "check-all-shards（扫描守卫：checks/ 下每一条守卫都在 check-all 里）" checks/check-all-shards.sh
run_check "test-app-cleanup (scratch bundles are unregistered on exit)" checks/test-app-cleanup.sh
run_check "test-defaults-cleanup (checks leave no preferences in the login home: scratch suites, staged apps' domains)" checks/test-defaults-cleanup.sh
run_check "keychain-unreachable-from-checks (no check reaches the real keychain, even when it fails)" checks/keychain-unreachable-from-checks.sh
run_check "engine-probe (bounded discovery, output and native child lifecycle)" scripts/check-engine-probe.sh
run_check "move-to-applications (the launch rule, the move against scratch folders, the disk image and its eject)" scripts/check-move-to-applications.sh
run_check "app-update (the feed, who updates, the state machine; a loopback feed and DMG, real images, the install at quit and swaps killed at random against scratch folders)" scripts/check-app-update.sh
run_check "sound-labels (macOS's sound classifier for listen describe=true: one window per 3 s, every label's own score)" scripts/check-sound-labels.sh
run_check "SrtFlowCoreChecks（核心库）" swiftpm run --arch arm64 SrtFlowCoreChecks
run_check "mcp-smoke-client（冒烟客户端断线、协议错误、超时和日志退出码）" python3 checks/MCP/SmokeClientChecks.py
run_check "merge-slot (merges only what a green run tested, one test at a time, a batch whole or not at all; re-runs only GitHub's own failures; against an in-memory GitHub)" python3 checks/MergeSlot/MergeSlotChecks.py
run_check "localization-coverage（界面文案两表配齐）" scripts/check-localization-coverage.sh
# 提示面板落点（scripts/check-instant-tooltip-panel.sh）**故意不在这里**：它要建
# 真实的 NSWindow/NSPanel，没有图形会话就会假红。按本文件开头的约定，真实窗口
# 一律走 GUI 冒烟流程（docs/testing/gui-smoke-testing.md）。
run_check "export-alpha-compositing（上层轨动画段 fill+matte）" scripts/check-export-alpha-compositing.sh
run_check "audio-library（清单解析的宽容边界 + 双语搜索）" scripts/check-audio-library.sh
# 只跑比对规则的自检。真正的预览性能 ratchet（起真 App 数活）**故意不在这里**：要图形
# 会话，基线也是按 GitHub runner 的环境记的 —— 它是 CI 第 1 组里单独的一步
#（.github/workflows/checks.yml，docs/architecture/preview-perf-ratchet.md）。
run_check "preview-perf-compare（性能 ratchet 的比对规则）" scripts/check-preview-perf.sh --self-test
run_check "timeline-zoom（缩放的锚点：钉指针 / 钉播放头 / 纵向按行认；播放跟随；记住的开关）" scripts/check-timeline-zoom.sh
run_check "main-thread-watchdog（主线程心跳：没卡不误报、卡了记时长 / context / 栈、stop 之后不记；挂起抓栈期间不分配、不卡死）" scripts/check-main-thread-watchdog.sh
run_check "freeze-frame（定格时间线变换）" scripts/check-freeze-frame.sh
run_check "media-import（拖文件进轨道的落点）" scripts/check-media-import.sh
run_check "listening（听声音的纯计算：ESTOI、拿掉谁涨多少、原声特征，和研究的 numpy 版逐数对账）" scripts/check-listening.sh
run_check "film-production (public plans, persisted evidence, sound and native anchors)" scripts/check-film-production.sh
run_check "optimized-media（优化媒体：判据、关键帧间隔、解码速度、真转一块、缓存）" scripts/check-optimized-media.sh
run_check "video-fade（上层视频轨铺满 + 画面渐变真产物）" scripts/check-video-fade.sh
# 盖一块（模糊 / 马赛克）真导出抽帧：只改那一块、高斯剖面、格子从左上角起算、只在那一段、形状压在上面、不算总长。
run_check "cover-export（盖一块：真导出抽帧）" scripts/check-cover-export.sh
# Several real ffmpeg exports: about five to six minutes on CI (2026-11-19).
run_check "export-frame-rate（生产导出滤镜：帧率 + 拼接链 + 分辨率）" scripts/check-export-frame-rate.sh
# 导出水印：开着 / 不开各导一遍抽帧比，每一段改动落在表上那一处、边界上正好换、缩小之后还在那一角。
run_check "export-watermark（导出水印：真导出抽帧）" scripts/check-export-watermark.sh
# 形状：预览画法和导出那张逐像素比（五种形状 × 动画状态）+ 真导出抽帧（入场 / 出场落在对的那一截）。
run_check "shape-render（形状：预览 = 成片，入场 / 出场动画）" scripts/check-shape-render.sh
# 预览取帧 + 真导出抽帧两边逐点对账（五种效果 + fill/matte），所以慢。
run_check "clip-animation（入场/出场动画：预览与成片对账）" scripts/check-clip-animation.sh
run_check "still-clip-encode（静帧真实产物）" scripts/check-still-clip-encode.sh
run_check "timeline-clipboard（复制粘贴：拿什么、换身份、撞上了往上抬、几组保住上下关系）" scripts/check-timeline-clipboard.sh
run_check "subtitle-burn-size（预览上的字幕和烧出来的一样大）" scripts/check-subtitle-burn-size.sh
run_check "text-render（画面文字：渲染图与成片逐点重合）" scripts/check-text-render.sh

test_defaults_remove_collected
if [ -n "${CI:-}" ]; then
  LEFT="$(test_defaults_left_since "${PREFERENCES_BEFORE}")"
  if [ -n "${LEFT}" ]; then
    echo "✗ preferences-left: these checks' preferences stayed in ~/Library/Preferences (docs/build/build-and-packaging.md):" >&2
    printf '%s\n' "${LEFT}" | sed 's/^/    /' >&2
    FAIL=$((FAIL + 1))
    FAILED_NAMES="${FAILED_NAMES} preferences-left"
  fi
fi

echo ""
echo "════════════════════════════════════════"
if [ -n "${SHARD}" ]; then
  echo "第 ${SHARD} 组（共 ${SHARD_TOTAL} 组）：通过 ${PASS} 项，失败 ${FAIL} 项"
  # 一项都没跑到就是分组写坏了，不能算绿。
  if [ $((PASS + FAIL)) -eq 0 ]; then
    echo "✗ 第 ${SHARD} 组一项检查都没跑 —— 分组写坏了" >&2
    exit 1
  fi
else
  echo "通过 ${PASS} 项，失败 ${FAIL} 项"
fi
if [ "${FAIL}" -gt 0 ]; then
  echo "失败的：${FAILED_NAMES}" >&2
  exit 1
fi
echo "All checks passed"
