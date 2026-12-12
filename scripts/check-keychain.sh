#!/usr/bin/env bash
# KeychainSecret 对真的系统钥匙串走一遍：存 → 有 → 读到 → 换 → 删; Connect's executor jobs too (the origin attribute through
# SecItemAdd / SecItemUpdate, `add` never synchronised and a duplicate, promote, storedOrigin, the content-checked write and delete).
#
# **不在 check-all.sh 里**：要一个能用的用户钥匙串（CI 的 runner 没有图形会话，钥匙串不一定开着，
# 假红 / 假绿都不能接受 —— 跳过更不能报成通过）。改 `Sources/SrtFlow/SkyStudio/SkyStudioKey.swift` 或 `Sources/SrtFlow/KeychainSecret.swift`（钥匙串的读写，Sky Studio 的 Key 也用它）之后本机跑一遍。
# 用专门的服务名（check.srtflow.keychain.<pid>，帐号 api-key / connect-candidate / connect-install），跑完一定删掉；检查进程全程禁用交互，任何需要授权的情况直接失败。
# 不跑交互读、不跑换签弹框变体：杀进程不能关掉已弹出的 SecurityAgent 窗口，见 2026-11-07 钥匙串案例。
#
# 用法：
#   scripts/check-keychain.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Rosetta 终端下必须显式指定 arm64（见 docs/build/）。
TRIPLE="arm64-apple-macosx15.0"

OUT="$(mktemp -d)/keychaincheck"
trap 'rm -rf "$(dirname "$OUT")"' EXIT
# A bundle id of its own, embedded in the binary: a process without one never reaches the keychain (KeychainNative.layer; Codex on
# PR #604 round 3, finding 6). A check app's id (checks/test-defaults-cleanup.sh; it writes no preferences); its items stay its own
# dedicated service.
INFO="$(dirname "$OUT")/Info.plist"
cat > "$INFO" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.srtflow.SrtFlow.keychaincheck</string>
<key>CFBundleName</key><string>keychaincheck</string>
</dict></plist>
PLIST

echo "==> 编译"
xcrun swiftc \
  -target "$TRIPLE" \
  -o "$OUT" \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$INFO" \
  Sources/SrtFlow/KeychainSecretExecutor.swift \
  Sources/SrtFlow/KeychainNative.swift \
  Sources/SrtFlow/KeychainDialogs.swift \
  Sources/SrtFlow/KeychainSecret.swift \
  Sources/SrtFlow/KeychainSecretCache.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioKey.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioKeychainNoticePolicy.swift \
  checks/Keychain/main.swift

echo "==> 跑（真的钥匙串）"
# 看门狗：万一弹了授权框、进程卡在框上，30 秒后杀掉并判红，不许无限挂着。
"$OUT" &
PID=$!
( sleep 30; kill -9 "$PID" 2>/dev/null ) &
WATCHDOG=$!
if wait "$PID"; then
  kill "$WATCHDOG" 2>/dev/null || true
else
  kill "$WATCHDOG" 2>/dev/null || true
  echo "✗ 钥匙串检查失败或卡住（可能弹了授权框）" >&2
  exit 1
fi
