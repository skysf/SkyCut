#!/bin/bash
# 真客户端实测用的隔离环境（MCP 按需说明方案第六节）：独立测试 App 身份 + 自己的回环端口上的假 Sky Studio + 假 Key。
# 和 scripts/gui-smoke/sky-studio/run.sh 同一套做法，只是身份、端口、目录都能换（并行的会话互不相撞），并且 assemble 和 start 分开：
# assemble 从给定仓库的 .build 里拷出 App 和小程序（拷完就和仓库无关，仓库可以换提交），start / stop 只管进程。
#
#   MEASURE_DIR=<目录> smoke-env.sh assemble <仓库>   # 组装 App、拷 ffmpeg 和假服务、造假服务的素材
#   MEASURE_DIR=<目录> smoke-env.sh start              # 起假服务和 App，等 socket
#   MEASURE_DIR=<目录> smoke-env.sh stop               # 停 App 和假服务，删测试身份的钥匙串项、设置、支持目录 (and its Caches and saved state)
# 可选：MEASURE_BUNDLE（默认 com.srtflow.SrtFlow.measure.skystudiosmoke，必须以 .skystudiosmoke 结尾：假 Key 只认这种身份）、
#      MEASURE_PORT（默认 18797）。不碰正式版、测试版、用户的工程和钥匙串里别的项；不发任何收费请求。
# MEASURE_BUNDLE is checked before anything is stopped, deleted or written: com.srtflow.<letters, digits, hyphens and
# dots>.skystudiosmoke, never the release or the beta (test_smoke_identity_ok); set but empty is refused.
# MEASURE_DIR is a session folder these scripts made (test_session_folder): any other existing folder is refused. The session
# holds its identity from start to stop (test_identity_hold): another session with the same identity is refused at start,
# touching nothing, and its stop leaves the identity's data, keychain item and preferences alone.
set -euo pipefail
. "$(dirname "$0")/../../test-app-cleanup.sh"
. "$(dirname "$0")/../../swiftpm.sh"
D="${MEASURE_DIR:?set MEASURE_DIR}"
BUNDLE="${MEASURE_BUNDLE-com.srtflow.SrtFlow.measure.skystudiosmoke}"
if ! test_smoke_identity_ok "$BUNDLE"; then
  echo "MEASURE_BUNDLE must be com.srtflow.<letters, digits, hyphens and dots>.skystudiosmoke, not the release or the beta" >&2
  exit 2
fi
case "${1:-}" in
  assemble|start|stop) ;;
  *) echo "usage: MEASURE_DIR=… $0 assemble <repo> | start | stop" >&2; exit 2 ;;
esac
if [ "$1" = stop ] && [ ! -e "$D" ] && [ ! -L "$D" ]; then
  echo "No session folder at $D: nothing of it to stop." >&2
  exit 0
fi
test_session_folder "$D" || exit 2
test_session_command "$D" || exit 2
trap 'test_unlock "$D/.skycut-test-session.busy"' EXIT
SESSION="$(test_session_name "$D")"
PORT="${MEASURE_PORT:-18797}"
NAME=SrtFlowMeasureSmoke
APP="$D/$NAME.app"
TEMPLATE="$D/app-template"
SUPPORT="$HOME/Library/Application Support/$BUNDLE"
KEY="sk-SSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSS"

# This session's app, server and pid file; the identity's data, keychain item and preferences only while this session may
# delete them (test_identity_mine: it holds the identity and no app with it runs any more).
stop_session() {
  stop_test_app "$APP/Contents/MacOS/$NAME"
  if [ -f "$D/server.pid" ]; then
    local pid command
    pid="$(cat "$D/server.pid")"
    case "$pid" in
      ''|*[!0-9]*) ;;
      *)
        command="$(ps -p "$pid" -o command= 2>/dev/null || true)"
        case "$command" in *"$D/fixture-repo/scripts/gui-smoke/sky-studio/server.py $PORT $D/assets "*) kill "$pid" 2>/dev/null || true ;; esac ;;
    esac
  fi
  rm -f "$D/server.pid"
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

assemble() {
  local repo="$1" build res plist built
  # Build the products copied below in this run, in that checkout: an earlier build can have left stale ones in the bin
  # path (on Xcode 27 a plain `swift build` builds elsewhere), and app-commit.txt below names the checkout's HEAD for them
  # (docs/bugfixes/2026-12-10-swiftpm-default-build-system.md, fix round 1).
  built="$(cd "$repo" && swiftpm build --arch arm64 2>&1)" || { printf '%s\n' "$built"; exit 1; }
  build="$(cd "$repo" && swiftpm build --arch arm64 --show-bin-path)"
  rm -rf "$TEMPLATE"
  mkdir -p "$D/assets" "$TEMPLATE/Contents/MacOS" "$TEMPLATE/Contents/Resources" "$TEMPLATE/Contents/Helpers"
  cp "$build/SrtFlow" "$TEMPLATE/Contents/MacOS/$NAME"
  res="$build/SrtFlow_SrtFlow.bundle"
  if [ -d "$res/Contents/Resources" ]; then ditto "$res/Contents/Resources" "$TEMPLATE/Contents/Resources"; else ditto "$res" "$TEMPLATE/Contents/Resources"; fi
  ditto "$res" "$TEMPLATE/Contents/Resources/SrtFlow_SrtFlow.bundle"
  ditto "$res" "$TEMPLATE/Contents/MacOS/SrtFlow_SrtFlow.bundle"
  cp "$repo/packaging/Info.plist" "$TEMPLATE/Contents/Info.plist"
  plist="$TEMPLATE/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $NAME" "$plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName $NAME" "$plist"
  cp "$build/skycut-mcp" "$TEMPLATE/Contents/Helpers/skycut-mcp"
  # The web-motion renderer next to it, where the App looks for it: without it set_motion cannot render in the test App.
  if [ ! -x "$build/skycut-web-motion" ]; then
    echo "No $build/skycut-web-motion: build it first with the native build system (swift build --build-system native --arch arm64 --product skycut-web-motion: scripts/swiftpm.sh)." >&2
    exit 1
  fi
  cp "$build/skycut-web-motion" "$TEMPLATE/Contents/Helpers/skycut-web-motion"
  # 引擎拷一份到本轮目录、显式指过去（2026-11-03：测试包不带引擎、覆盖路径又指向 Downloads 时只得到 not ready）。
  cp "$repo/vendor/ffmpeg" "$D/ffmpeg"
  # 假服务按仓库的布局找夹具（parents[3]/checks/SkyStudio/Fixtures），所以拷一份最小的仓库布局。
  rm -rf "$D/fixture-repo"
  mkdir -p "$D/fixture-repo/scripts/gui-smoke" "$D/fixture-repo/checks/SkyStudio"
  ditto "$repo/scripts/gui-smoke/sky-studio" "$D/fixture-repo/scripts/gui-smoke/sky-studio"
  cp "$repo/scripts/gui-smoke/mcpclient.py" "$D/fixture-repo/scripts/gui-smoke/mcpclient.py"
  ditto "$repo/checks/SkyStudio/Fixtures" "$D/fixture-repo/checks/SkyStudio/Fixtures"
  rm -rf "$D/fixture-repo/scripts/gui-smoke/sky-studio/__pycache__"
  ( cd "$repo" && git rev-parse HEAD ) > "$D/app-commit.txt"
  if [ ! -s "$D/assets/narration.wav" ]; then
    say -v Samantha -r 145 -o "$D/assets/narration.aiff" "Hello world, this is the first line."
    "$D/ffmpeg" -y -v error -i "$D/assets/narration.aiff" -ac 1 -ar 44100 "$D/assets/narration.wav"
  fi
  # 假服务的成品素材和 work/ 下的几样（同 run.sh）。
  mkdir -p "$D/work"
  "$D/ffmpeg" -y -v error -stream_loop 2 -i "$D/assets/narration.wav" "$D/work/reference.wav"
  "$D/ffmpeg" -y -v error -f lavfi -i color=c=steelblue:s=640x640:r=24 -t 2 -an -c:v libx264 -pix_fmt yuv420p "$D/assets/video.mp4"
  "$D/ffmpeg" -y -v error -f lavfi -i color=c=steelblue:s=640x640 -frames:v 1 -update 1 "$D/assets/picture.png"
  cp "$D/assets/video.mp4" "$D/work/motion.mp4"
  cp "$D/assets/picture.png" "$D/work/subject.png"
  echo "Staged the measurement App from $(cat "$D/app-commit.txt") in $TEMPLATE"
}

start() {
  test_identity_hold "$BUNDLE" "$SESSION" "$D" || exit 2
  trap stop EXIT
  test_app_exit_signals
  stop_session
  ditto "$TEMPLATE" "$APP"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE" "$APP/Contents/Info.plist"
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1
  mkdir -p "$D/optimized-media"
  python3 - "$PORT" "$D" <<'SERVER'
import subprocess, sys
from pathlib import Path
port, root = sys.argv[1:]
with open(root + "/server.log", "w") as log:
    server = subprocess.Popen(["python3", root + "/fixture-repo/scripts/gui-smoke/sky-studio/server.py", port, root + "/assets", root + "/ffmpeg"],
                              stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
Path(root + "/server.pid").write_text(str(server.pid))
SERVER
  python3 - "$PORT" <<'READY'
import sys, time, urllib.request
for _ in range(60):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/__log", timeout=1):
            break
    except OSError:
        time.sleep(0.5)
else:
    raise SystemExit("loopback fixture server did not become ready")
READY
  defaults write "$BUNDLE" appLanguage en
  open -g -n --env "SRTFLOW_SKYSTUDIO_API_BASE=http://127.0.0.1:$PORT/api/skycut/v1" \
    --env "SRTFLOW_SMOKE_CACHE_DIR=$D/optimized-media" --env "SRTFLOW_SMOKE_SKYSTUDIO_KEY=$KEY" \
    --env "SRTFLOW_FFMPEG=$D/ffmpeg" --env SRTFLOW_SMOKE_MUTE=1 "$APP"
  for _ in $(seq 1 90); do
    if [ -S "$SUPPORT/mcp.sock" ]; then
      trap 'test_unlock "$D/.skycut-test-session.busy"' EXIT # the session goes on, holding its identity
      echo "ready: $APP (socket $SUPPORT/mcp.sock, port $PORT)"
      return 0
    fi
    sleep 0.5
  done
  echo "test App did not start" >&2
  return 1
}

case "$1" in
  assemble) assemble "${2:?repo}" ;;
  start) start ;;
  stop) stop ;;
esac
