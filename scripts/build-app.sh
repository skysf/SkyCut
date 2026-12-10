#!/usr/bin/env bash
# SkyCut 打包脚本（仅依赖 Command Line Tools，无需完整 Xcode）
#
# 用法：
#   VERSION=1.0.0 scripts/build-app.sh   # 正式发版：显式指定版本号
#   scripts/build-app.sh                 # 开发版：版本号取最近的 git tag
#
# 产物：
#   dist/SkyCut.app
#   dist/SkyCut-<VERSION>-arm64.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# 产品名 SkyCut（.app、可执行文件、DMG 都叫它）；SwiftPM 的产品和资源包沿用代码名 SrtFlow
# （docs/architecture/product-name.md）。
APP_NAME=SkyCut
PRODUCT=SrtFlow
DIST=dist

# 版本号不写死默认值：以前是 VERSION="${VERSION:-0.3.0}"，发到 0.4.1 了那行还留在
# 0.3.0，不传 VERSION 就会打出贴着旧版本号的包（dist/ 里真出现过这种产物）。
# 改成兜底取最近的 tag —— 它跟着发布自动走，不会腐烂；HEAD 领先 tag 时明确警告。
#
# 注意下面凡是紧跟中文的变量都写成 ${VAR} 而不是裸 $VAR：bash 展开裸变量名时会把
# 多字节字符的首字节也算进名字里（"v$VERSION，" 去找的是 VERSION\xef），配上
# set -u 就是 unbound variable 当场挂掉。与 bash 版本、locale 都无关，5.3 照样中。
# 本仓库的 .sh 全是中文提示，加变量时先想一下这条。详见
# docs/bugfixes/2026-08-06-build-version-and-shell-traps.md
if [ -z "${VERSION:-}" ]; then
  # pipefail 下 git 失败会让整条赋值以 128 退出、走不到下面的报错，所以兜 || true
  VERSION="$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
  if [ -z "${VERSION}" ]; then
    echo "✗ 未传 VERSION，也取不到 git tag（不在 git 仓库？）。" >&2
    echo "  请显式指定：VERSION=x.y.z $0" >&2
    exit 1
  fi
  AHEAD="$(git rev-list --count "v${VERSION}..HEAD" 2>/dev/null || echo 0)"
  if [ "${AHEAD}" -gt 0 ]; then
    echo "⚠️  未传 VERSION，回退到最近的 tag v${VERSION}，但 HEAD 已领先 ${AHEAD} 个提交。"
    echo "    这是开发版产物；正式发版请显式指定：VERSION=x.y.z $0"
  fi
fi

# Before the compile: no Developer ID of the team (unless SKYCUT_ALLOW_ADHOC=1, a build for oneself), an expired or unknown
# certificate, or a notary profile notarytool cannot use stops the build here.
scripts/signing/notarize.sh --check

echo "==> swift build -c release (arm64, -O)"
swiftpm build -c release --arch arm64
BUILD_DIR="$(swiftpm build -c release --arch arm64 --show-bin-path)"

# Debug-only test hooks never ship: a release binary that still names one is refused here (SRTFLOW_TEST_UPLOAD_DROPS lives in
# Sources/SrtFlow/CloudMedia/CloudUploadFault.swift inside #if DEBUG; docs/architecture/sky-studio-jobs.md).
scripts/debug-hook-probe.sh "$BUILD_DIR/$PRODUCT"
# Nor does a pointer that outlives the call it was made for, undefined behaviour the optimizer may turn into garbage (the
# paragraph style of every text overlay until 2026-12-10): the release build stops here when its compile reported one
# (docs/architecture/text-overlays.md, "Pointers handed to CoreText outlive the create call").
scripts/check-temporary-pointers.sh "$BUILD_DIR"

APP="$DIST/$APP_NAME.app"
DMG="$DIST/$APP_NAME-$VERSION-arm64.dmg"
# A run that fails after it began writing dist/ deletes what it wrote (FBS1 6): no unsigned or un-notarized app or DMG
# stays there under a release's name.
WROTE_APP=0
WROTE_DMG=0
discard_unfinished() {
  if [ "$1" -ne 0 ] && [ "${WROTE_APP}" = 1 ]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$APP" \
      >/dev/null 2>&1 || true
    rm -rf "$APP"
  fi
  if [ "$1" -ne 0 ] && [ "${WROTE_DMG}" = 1 ]; then
    rm -f "$DMG"
  fi
}
trap 'discard_unfinished $?' EXIT
echo "==> 组装 $APP"
WROTE_APP=1
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 二进制：strip 掉符号，保持体积最小
cp "$BUILD_DIR/$PRODUCT" "$APP/Contents/MacOS/$APP_NAME"
strip -xS "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || true

# SwiftPM 资源包（en / zh-Hans 本地化）
RES_BUNDLE="$BUILD_DIR/SrtFlow_SrtFlow.bundle"
if [ -d "$RES_BUNDLE/Contents/Resources" ]; then
    ditto "$RES_BUNDLE/Contents/Resources" "$APP/Contents/Resources"
elif [ -d "$RES_BUNDLE" ]; then
    ditto "$RES_BUNDLE" "$APP/Contents/Resources"
fi
# 资源包里可能带一个它自己的 Info.plist，避免与 App 的冲突
rm -f "$APP/Contents/Resources/Info.plist"

cp packaging/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"

# 随包的 ffmpeg：视频压缩与烧制字幕都靠它。放 Contents/Helpers（Apple 约定的
# 附属可执行文件位置），App 以独立进程调用。
echo "==> 内置 ffmpeg"
if [ ! -x vendor/ffmpeg ]; then
    echo "   vendor/ffmpeg 不存在，先获取"
    scripts/vendor-ffmpeg.sh
fi
mkdir -p "$APP/Contents/Helpers"
cp vendor/ffmpeg "$APP/Contents/Helpers/ffmpeg"
chmod +x "$APP/Contents/Helpers/ffmpeg"
# GPL 合规：许可说明随包，方便使用者查到 ffmpeg 的授权与源码途径。
# 每次打包都重新生成再拷：vendor/ 不入库，这份文案原本只在重新获取 ffmpeg 时
# 写一次，仓库换了授权它不会跟着变 —— 0.5.0 打包实测撞过（LICENSE 已经是
# AGPL-3.0，包里这份仍写着 MIT）。这是给用户看的授权声明，不能拷陈的。
scripts/vendor-ffmpeg.sh --readme-only
cp vendor/README.md "$APP/Contents/Resources/ffmpeg-LICENSE.md"

# AI 客户端（Claude、Codex……）启动的 MCP 小程序，和 ffmpeg 一样放 Helpers。
# 客户端配置里写的就是这个路径；它从自己的位置往上找到所在的 App
# （docs/architecture/ai-control-mcp.md）。上面那条 swift build 已经把它一起编了。
echo "==> 内置 skycut-mcp"
cp "$BUILD_DIR/skycut-mcp" "$APP/Contents/Helpers/skycut-mcp"
strip -xS "$APP/Contents/Helpers/skycut-mcp" 2>/dev/null || true
chmod +x "$APP/Contents/Helpers/skycut-mcp"

# The web-motion renderer: it runs AI-written page code, so it runs outside SkyCut's own process (SkyCut can kill it).
# Same place and same signing as skycut-mcp (docs/architecture/web-motion-renderer.md).
echo "==> 内置 skycut-web-motion"
cp "$BUILD_DIR/skycut-web-motion" "$APP/Contents/Helpers/skycut-web-motion"
strip -xS "$APP/Contents/Helpers/skycut-web-motion" 2>/dev/null || true
chmod +x "$APP/Contents/Helpers/skycut-web-motion"

# 图标：脚本生成 iconset → iconutil 合成 icns（仓库中不放二进制图标文件）
echo "==> 生成图标"
ICONSET="$(mktemp -d)/SkyCut.iconset"
swift scripts/make-icon.swift "$ICONSET" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/SkyCut.icns"
rm -rf "$(dirname "$ICONSET")"

# Signing only through scripts/signing/ (docs/architecture/code-signing-and-permissions.md): the pinned Developer ID with
# the hardened runtime, nested code first (ad-hoc only with SKYCUT_ALLOW_ADHOC=1). Then notarized and stapled, so the
# app inside the DMG opens directly, offline too.
echo "==> codesign"
scripts/signing/sign-app.sh "$APP"
echo "==> notarize the app"
scripts/signing/notarize.sh "$APP"

# DMG: the real App / Applications icons, the six-language install background and the fixed Finder layout (no Finder
# automation); then signed, notarized and stapled itself.
echo "==> 生成 DMG"
WROTE_DMG=1
/bin/bash scripts/build-dmg.sh "$APP" "$DMG"
echo "==> sign and notarize the DMG"
scripts/signing/sign-dmg.sh "$DMG"
scripts/signing/notarize.sh "$DMG"

echo
echo "完成："
du -sh "$APP" "$DMG"
