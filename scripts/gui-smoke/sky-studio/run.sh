#!/usr/bin/env bash
# 独立测试 App + 本机假 Sky Studio。只装假 Key，不碰生产钱包；stop 清理测试身份 (its data folders included: it never uses the user's).
# The identity is checked before anything is stopped, deleted or written: com.srtflow.<letters, digits, hyphens, dots>.skystudiosmoke,
# never the release or the beta (test_smoke_identity_ok). Unset means the default; set but empty is refused.
# SKYSTUDIO_SMOKE_DIR is a session folder these scripts made (test_session_folder): any other existing folder is refused. The
# session holds its identity from start to stop (test_identity_hold): a second session with the same identity is refused at
# start, touching nothing, and its stop leaves the identity's data, keychain item and preferences alone.
# 同一台机器上几个会话同时跑：各自给 SKYSTUDIO_SMOKE_DIR、SKYSTUDIO_SMOKE_BUNDLE（必须以 .skystudiosmoke 结尾，假 Key 只认这种身份）、
# SKYSTUDIO_SMOKE_PORT，冒烟脚本按同样的环境变量找自己的服务和 App（只换目录不够：默认的身份和端口是共用的）。
# SKYSTUDIO_SMOKE_CONTROL（JSON）是假服务起手的控制项（/me 的两个池、读稿每批的字数上限这些 App 启动就读的），见 server.py。
set -euo pipefail
cd "$(dirname "$0")/../../.."
. scripts/swiftpm.sh
. scripts/test-app-cleanup.sh
REPO="$PWD"
D="${SKYSTUDIO_SMOKE_DIR:-/private/tmp/srtflow-skystudio-smoke}"
APP="$D/SrtFlowSkyStudioSmoke.app"
BUNDLE="${SKYSTUDIO_SMOKE_BUNDLE-com.srtflow.SrtFlow.skystudiosmoke}"
if ! test_smoke_identity_ok "$BUNDLE"; then
  echo "SKYSTUDIO_SMOKE_BUNDLE must be com.srtflow.<letters, digits, hyphens and dots>.skystudiosmoke, not the release or the beta" >&2
  exit 2
fi
if [ "${1:-}" = stop ] && [ ! -e "$D" ] && [ ! -L "$D" ]; then
  echo "No session folder at $D: nothing of it to stop." >&2
  exit 0
fi
test_session_folder "$D" || exit 2
test_session_command "$D" || exit 2
trap 'test_unlock "$D/.skycut-test-session.busy"' EXIT
SESSION="$(test_session_name "$D")"
SUPPORT="$HOME/Library/Application Support/$BUNDLE"
PORT="${SKYSTUDIO_SMOKE_PORT:-18766}"
# This session's app, server and pid files; the identity's data, keychain item and preferences only while this session may
# delete them (test_identity_mine: it holds the identity and no app with it runs any more).
stop_session() {
  stop_test_app "$APP/Contents/MacOS/SrtFlowSkyStudioSmoke"
  # PID 会被系统复用；App 只按完整路径停，服务器还要核对命令和本轮素材目录。
  if [ -f "$D/server.pid" ]; then
    local server_pid server_command
    server_pid="$(cat "$D/server.pid")"
    case "$server_pid" in
      ''|*[!0-9]*) ;;
      *)
        server_command="$(ps -p "$server_pid" -o command= 2>/dev/null || true)"
        case "$server_command" in
          *"scripts/gui-smoke/sky-studio/server.py $PORT $D/assets "*) kill "$server_pid" 2>/dev/null || true ;;
        esac
        ;;
    esac
  fi
  rm -f "$D/app.pid" "$D/server.pid"
  if test_identity_mine "$BUNDLE" "$SESSION"; then
    remove_test_app "$APP" "$BUNDLE"
    security delete-generic-password -a api-key -s "$BUNDLE.skystudio" >/dev/null 2>&1 || true
    defaults delete "$BUNDLE" >/dev/null 2>&1 || true
  else
    remove_test_app "$APP" ""
  fi
}
stop() {
  stop_session
  test_identity_release "$BUNDLE" "$SESSION"
  test_unlock "$D/.skycut-test-session.busy"
}
if [ "${1:-}" = stop ]; then stop; exit 0; fi
test_identity_hold "$BUNDLE" "$SESSION" "$D" || exit 2
trap stop EXIT
test_app_exit_signals
stop_session
mkdir -p "$D/assets" "$D/work" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
# Build what is copied below in this run: products an earlier build left in the bin path can be stale (on Xcode 27 a
# plain `swift build` builds elsewhere; docs/bugfixes/2026-12-10-swiftpm-default-build-system.md, fix round 1).
BUILD_OUT="$(swiftpm build --arch arm64 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD="$(swiftpm build --arch arm64 --show-bin-path)"
cp "$BUILD/SrtFlow" "$APP/Contents/MacOS/SrtFlowSkyStudioSmoke"
RES="$BUILD/SrtFlow_SrtFlow.bundle"
if [ -d "$RES/Contents/Resources" ]; then ditto "$RES/Contents/Resources" "$APP/Contents/Resources"; else ditto "$RES" "$APP/Contents/Resources"; fi
ditto "$RES" "$APP/Contents/Resources/SrtFlow_SrtFlow.bundle"
ditto "$RES" "$APP/Contents/MacOS/SrtFlow_SrtFlow.bundle"
cp packaging/Info.plist "$APP/Contents/Info.plist"
P="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable SrtFlowSkyStudioSmoke' "$P"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE" "$P"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName SrtFlowSkyStudioSmoke' "$P"
cp "$BUILD/skycut-mcp" "$APP/Contents/Helpers/skycut-mcp"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
FF="${SRTFLOW_FFMPEG:-$REPO/vendor/ffmpeg}"
# 一份原生语音夹具反复使用；进程超时必须红，不能挂住后面的真 App 验证。
if [ ! -s "$D/assets/narration.wav" ]; then
  python3 - "$D/assets/narration.aiff" <<'SPEECH'
import subprocess
import sys
subprocess.run(["say", "-v", "Samantha", "-r", "145", "-o", sys.argv[1], "Hello world, this is the first line."], check=True, timeout=30)
SPEECH
  "$FF" -y -v error -i "$D/assets/narration.aiff" -ac 1 -ar 44100 "$D/assets/narration.wav"
fi
"$FF" -y -v error -stream_loop 2 -i "$D/assets/narration.wav" "$D/work/reference.wav"
# 克隆的参考录音至少 10 秒有效人声（docs/architecture/voice-library.md）：同一句循环 7 遍约 17 秒、人声 14 秒多；
# reference.wav 照旧约 7 秒，多模态参考的总时长上限（15 秒）还要它。
"$FF" -y -v error -stream_loop 6 -i "$D/assets/narration.wav" "$D/work/voice-sample.wav"
"$FF" -y -v error -f lavfi -i color=c=steelblue:s=640x640:r=24 -t 2 -an -c:v libx264 -pix_fmt yuv420p "$D/assets/video.mp4"
"$FF" -y -v error -f lavfi -i color=c=steelblue:s=640x640 -frames:v 1 -update 1 "$D/assets/picture.png"
cp "$D/assets/video.mp4" "$D/work/motion.mp4"
cp "$D/assets/picture.png" "$D/work/subject.png"
python3 - "$PORT" "$D" "$FF" <<'SERVER'
from pathlib import Path
import subprocess
import sys
port, root, ffmpeg = sys.argv[1:]
with open(root + "/server.log", "w") as log:
    server = subprocess.Popen(["python3", "scripts/gui-smoke/sky-studio/server.py", port, root + "/assets", ffmpeg], stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
Path(root + "/server.pid").write_text(str(server.pid))
SERVER
python3 - "$PORT" <<'READY'
import sys
import time
import urllib.request
for attempt in range(60):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/__log", timeout=1):
            break
    except OSError:
        time.sleep(0.5)
else:
    raise SystemExit("Loopback fixture server did not become ready")
READY
defaults write "$BUNDLE" appLanguage "${SRTFLOW_SMOKE_LANGUAGE:-en}"
# 升级前就开着全部权限（声音 PR 7）：起之前把权限模式写好，App 读到假 Key 时应当自己记上长期授权（voice_consent.py migrated）。
if [ -n "${SRTFLOW_SMOKE_ACCESS_MODE:-}" ]; then defaults write "$BUNDLE" SrtFlow.ai.accessMode.v1 "${SRTFLOW_SMOKE_ACCESS_MODE}"; fi
if [ -n "${1:-}" ]; then defaults write "$BUNDLE" SrtFlow.skystudio.dailyCreditLimit -float "$1"; fi
open -g -n --env "SRTFLOW_SKYSTUDIO_API_BASE=http://127.0.0.1:$PORT/api/skycut/v1" \
  --env "SRTFLOW_SMOKE_CACHE_DIR=$D/optimized-media" \
  --env "SRTFLOW_SMOKE_SKYSTUDIO_KEY=sk-SSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSS" \
  --env "SRTFLOW_FFMPEG=$FF" --env SRTFLOW_SMOKE_MUTE=1 "$APP"
for _ in $(seq 1 60); do
  if [ -S "$SUPPORT/mcp.sock" ]; then
    trap 'test_unlock "$D/.skycut-test-session.busy"' EXIT # the session goes on, holding its identity
    echo "Local Sky Studio smoke ready: $D"
    exit 0
  fi
  sleep 0.5
done
echo 'Test App did not start' >&2
exit 1
