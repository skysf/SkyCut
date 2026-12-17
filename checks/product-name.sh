#!/usr/bin/env bash
# 产品名与代码名（docs/architecture/product-name.md）：给用户和 AI 看的名字是 SkyCut，身份类的名字沿用 SrtFlow。
#
# 为什么：2026-10-18 改名 SkyCut 时定的。身份类的名字一改，macOS 就当成另一个 App —— 录屏、麦克风、下载文件夹、
# 钥匙串的授权全部重给，UserDefaults 换了域、记住的设置清零；数据文件夹换名等于把用户存的剪辑风格、下载的配音模型、
# 录屏的恢复账本丢在旧文件夹里；小程序和 App 之间的内部名字一改，老会话里的小程序就连不上新 App。
# 这些名字用户看不见，「顺手把改名做彻底」正是最容易犯的错，所以钉住。
#
# 钉着：
#   1. 身份：bundle id、测试版的 bundle id、UTType 标识、钥匙串 service (the signing team: checks/release-signing.sh)；
#   2. 数据：Application Support / Caches / Logs 下的 SrtFlow 文件夹（names in AppDataFolder, each store taking its own）、fal 的两个 UserDefaults 键；
#   3. 通道：小程序 ↔ App 的内部工具名和 /tmp 兜底的 socket 前缀；
#   4. 看得见的：App 名、可执行文件、打包脚本的 APP_NAME、小程序的产品名、两处 MCP 服务器名都是 SkyCut / skycut；
#   5. 工程后缀和 AI 的子文件夹：新存的用 .skycut、新建的子文件夹叫 SkyCut，老的 .srtflowproj 和 SrtFlow 子文件夹照认、只有一处在认。
set -euo pipefail
cd "$(dirname "$0")/.."

FAILED=0
fail() {
  echo "✗ $*" >&2
  FAILED=1
}
# 文件里有没有这一段字面量（-F：不当正则）。
has() { [ "$({ grep -cF -- "$2" "$1" || true; })" -gt 0 ]; }
require() {
  local file="$1" text="$2" why="$3"
  if ! has "${file}" "${text}"; then
    fail "${file} 里找不到 ${text}：${why}"
  fi
}
plist_value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

PLIST="packaging/Info.plist"
KEEP="身份类的名字沿用 SrtFlow，改了用户的授权、设置或数据就丢了"

echo "==> 1. 身份"
if [ "$(plist_value "${PLIST}" CFBundleIdentifier)" != "com.srtflow.SrtFlow" ]; then
  fail "${PLIST} 的 CFBundleIdentifier 不是 com.srtflow.SrtFlow：${KEEP}"
fi
require scripts/build-beta-app.sh 'Set :CFBundleIdentifier com.srtflow.SrtFlow.beta' "测试版的 bundle id，${KEEP}"
for type in project srt ass ssa transition filter timeline-items audio-library-item; do
  require "${PLIST}" "<string>com.srtflow.${type}</string>" "老工程、老字幕、拖放载荷都按这个标识认"
done
require Sources/SrtFlow/SkyStudio/SkyStudioKey.swift '(Bundle.main.bundleIdentifier ?? "com.srtflow.SrtFlow") + ".skystudio"' "钥匙串里 Sky Studio Key 的 service（改了用户存的 Key 就找不到了）"
require Sources/SrtFlow/SkyStudio/SkyStudioConnectInstall.swift 'static let account = "connect-install"' "Connect's install credential: its keychain account beside the key (renamed, every install would be a new one to Sky Studio)"
require Sources/SrtFlow/SkyStudio/SkyStudioConnectInstall.swift 'KeychainSecret(service: SkyStudioKey.defaultService, account: account,' "the install credential lives under the key's own service"
require Sources/SrtFlow/SkyStudio/SkyStudioConnectCandidate.swift 'static let account = "connect-candidate"' "a Connect candidate left from before is found by this name at the next launch"
require Sources/SrtFlow/SkyStudio/SkyStudioConnectCandidate.swift 'KeychainSecret(service: SkyStudioKey.defaultService, account: account,' "the candidate lives under the key's own service"

echo "==> 2. 数据文件夹与设置的键"
# Every store's folder name is in AppDataFolder (the release's and the beta's; other apps keep the same names in a folder of their
# own: checks/test-defaults-cleanup.sh section 5, swift run SrtFlowCoreChecks), and each store takes its own case from it.
FOLDERS=Sources/SrtFlowCore/AppDataFolder.swift
require "${FOLDERS}" 'public static let releaseIdentities: Set<String> = ["com.srtflow.SrtFlow", "com.srtflow.SrtFlow.beta"]' \
  "only the release and the beta use the user's data folders"
store_folder() {
  local name="$1" folder="$2" file="$3" why="$4"
  require "${FOLDERS}" "case ${name} = \"${folder}\"" "${why}"
  # AppDataFolder.url stops where the store stopped before; AlphaSources, which went without a folder, asks current.url.
  local call="AppDataFolder.url(.${name})"
  if [ "${name}" = alphaSources ]; then call="AppDataFolder.current.url(.alphaSources)"; fi
  require "${file}" "${call}" "${why}"
}
store_folder recipes SrtFlow/Recipes Sources/SrtFlow/AIRecipeStore.swift "用户存的剪辑风格"
store_folder skyStudioContent SrtFlow/SkyStudioContent Sources/SrtFlow/SkyStudio/SkyStudioContentCache.swift "this Mac's copies of Sky Studio's styles"
store_folder versions SrtFlow/Versions Sources/SrtFlow/ProjectVersionStore.swift "saved project versions"
store_folder updates SrtFlow/Updates Sources/SrtFlow/AppUpdate/AppUpdater.swift "the updater's downloads and staged copy"
store_folder audioLibrary SrtFlow/AudioLibrary Sources/SrtFlow/AudioLibraryCache.swift "音频库缓存"
store_folder kokoroVoices SrtFlow/Voices/Kokoro-82M-CoreML Sources/SrtFlow/KokoroVoicePack.swift "下载的配音模型（333 MB）"
store_folder stillClips SrtFlow/StillClips Sources/SrtFlow/StillImageClipFactory.swift "静帧缓存"
store_folder alphaSources SrtFlow/AlphaSources Sources/SrtFlow/AlphaSourceCopies.swift "copies of videos with transparency"
store_folder optimizedMedia SrtFlow/OptimizedMedia Sources/SrtFlow/OptimizedMedia/OptimizedMediaStore.swift "优化媒体缓存"
store_folder transcripts SrtFlow/Transcripts Sources/SrtFlow/SubtitleGen/TranscriptSidecarStore.swift "转写缓存"
store_folder contentHashes SrtFlow/ContentHashes Sources/SrtFlow/EditContentHashes.swift "each media file's content hash (the word index keys)"
store_folder previewBases SrtFlowPreview Sources/SrtFlow/VideoEditBlackBaseVideo.swift "the preview's base movies"
require Sources/SrtFlow/ScreenRecordingCoordinator.swift 'bundleIdentifier: AppDataFolder.current.name' "录屏账本按原 bundle id 隔离，不改产品身份（a process without a bundle id never uses the release's）"
require Sources/SrtFlow/MainThreadWatchdog.swift '"Logs/SrtFlow"' "卡顿日志的位置（docs/testing/main-thread-stalls.md）"
require Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift '"SrtFlow.skystudio.me.v1"' "上一次问到的 Sky Studio 授权（断网时照它用到 valid_until）"
require Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift '"SrtFlow.skystudio.deadKeyPending.v1"' "a key Disconnect could not delete stays out of use until its delete succeeds"

echo "==> 3. 小程序 ↔ App 的通道"
BRIDGE="Sources/SrtFlowMCPKit/MCPBridge.swift"
require "${BRIDGE}" '"_srtflow_probe"' "老会话里的小程序用它探 App，改了就连不上新 App"
require "${BRIDGE}" '"_srtflow_catalog"' "老会话里的小程序用它换清单"
require "${BRIDGE}" '"/tmp/srtflow-mcp-' "socket 路径太长时的兜底，两边要算出同一个"

echo "==> 4. 看得见的名字是 SkyCut"
for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
  if [ "$(plist_value "${PLIST}" "${key}")" != "SkyCut" ]; then
    fail "${PLIST} 的 ${key} 不是 SkyCut"
  fi
done
require scripts/build-app.sh 'APP_NAME=SkyCut' "打包出来的 .app、可执行文件、DMG 都叫 SkyCut"
require Package.swift '.executable(name: "skycut-mcp", targets: ["SrtFlowMCP"])' "小程序叫 skycut-mcp"
require Sources/SrtFlowMCPKit/MCPServerCore.swift 'public static let serverName = "skycut"' "MCP 服务器名（工具在客户端里叫 mcp__skycut__…）"
require Sources/SrtFlow/AIClientConfigFiles.swift 'static let serverName = "skycut"' "「连接 AI」写进客户端配置的名字要和小程序报的一样"

echo "==> 5. 工程后缀和 AI 的子文件夹：新的叫 SkyCut，老的照认"
EXTENSIONS=""
for i in $(seq 0 20); do
  if [ "$(plist_value "${PLIST}" "UTExportedTypeDeclarations:${i}:UTTypeIdentifier")" = "com.srtflow.project" ]; then
    EXTENSIONS="$(plist_value "${PLIST}" "UTExportedTypeDeclarations:${i}:UTTypeTagSpecification:public.filename-extension")"
    break
  fi
done
FIRST_EXTENSION="$(printf '%s\n' "${EXTENSIONS}" | sed -n '2p' | tr -d '[:space:]')"
if [ "${FIRST_EXTENSION}" != "skycut" ] || [ "$({ grep -c 'srtflowproj' <<<"${EXTENSIONS}" || true; })" -ne 1 ]; then
  fail "${PLIST} 里 com.srtflow.project 的后缀要先写 skycut（新存的工程用它）、再写 srtflowproj（老工程照样认）：现在是 ${EXTENSIONS}"
fi
require Sources/SrtFlow/VideoEditProjectFile.swift 'static let fileExtension = "skycut"' "新存的工程用 .skycut"
require Sources/SrtFlow/VideoEditProjectFile.swift 'static let legacyFileExtension = "srtflowproj"' "改名之前的工程照样认"
require Sources/SrtFlow/DefaultFolder.swift 'static let aiFolderName = "SkyCut"' "AI 新建的子文件夹叫 SkyCut"
require Sources/SrtFlow/DefaultFolder.swift 'static let legacyAIFolderName = "SrtFlow"' "已有的 SrtFlow 子文件夹接着用、照样认"
require Sources/SrtFlow/AIWorkspace.swift 'Self.outputFolder(kind, in: startFolder(project: project))' "AI 的输出位置从起点算"
require Sources/SrtFlow/AIWorkspace.swift 'DefaultFolder.aiFolder(in: start, isFolder: isFolder)' "AI 的输出位置经 aiFolder 挑新旧名字"
require Sources/SrtFlow/AIMediaScan.swift 'DefaultFolder.aiFolderNames' "列文件夹时两个名字的输出文件夹都跳过"
# 认不认得一个文件是工程只有 isProjectFile 一处：别处再拿后缀直接比，老的 .srtflowproj 就认不出来了。
STRAY="$({ grep -rnE 'pathExtension(\.lowercased\(\))? *[!=]= *VideoEditProjectFile\.fileExtension' Sources --include='*.swift' || true; })"
if [ -n "${STRAY}" ]; then
  fail "认工程文件要问 VideoEditProjectFile.isProjectFile，不许拿后缀直接比（老的 .srtflowproj 会认不出来）：
${STRAY}"
fi
STRAY_FOLDER="$({ grep -rn 'appendingPathComponent(DefaultFolder\.aiFolderName' Sources --include='*.swift' || true; })"
if [ -n "${STRAY_FOLDER}" ]; then
  fail "AI 的子文件夹要经 DefaultFolder.aiFolder 挑（已有 SrtFlow 的接着用）：
${STRAY_FOLDER}"
fi

if [ "${FAILED}" -ne 0 ]; then
  echo "规范：docs/architecture/product-name.md —— 给用户和 AI 看的写 SkyCut，身份类的名字永远不改。" >&2
  exit 1
fi
echo "✓ product-name：身份沿用 SrtFlow、看得见的是 SkyCut"
