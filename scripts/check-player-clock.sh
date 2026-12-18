#!/usr/bin/env bash
# PlayerClock 悬停预览（peek/endPeek/displayTime）状态机的自检，
# 以及播放头的慢读法（PacedPlayhead：播放中不跟、停下追上一次），
# 和卸片之后晚到的时间回调不许把播放头写回去（真播放器 + ffmpeg 现做的小视频）；
# a stop before the end (PlaybackStop, the receipt's spots): reached from the master clock's tick, dropped by Pause or a seek.
#
# 用法：
#   scripts/check-player-clock.sh
#
# 与 check-project-file.sh 同一套编法：被测代码在 SrtFlow app target 里，
# SwiftPM 不允许两个 target 共用源文件，所以单独编成自检二进制来跑。
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# Rosetta 终端下必须显式指定 arm64，否则会去编 x86_64（见 docs/build/）。
ARCH_FLAG="--arch arm64"
TRIPLE="arm64-apple-macosx15.0"

FOLLOWERS=Sources/SrtFlow/VideoEditPlayheadFollowers.swift
for entrance in hoverPeek markerPeek; do
  if ! sed -n "/func ${entrance}(/,/^    }/p" Sources/SrtFlow/VideoEditTimelineView.swift |
       grep -Fc 'guard !clock.isPlaying' >/dev/null; then
    echo "FAIL: ${entrance} must leave the readout on the playhead while playing" >&2
    exit 1
  fi
done
grep -Fq '.onReceive(TransportReadout.updates(of: clock))' "$FOLLOWERS" &&
  grep -Fq 'if next != shown { shown = next }' "$FOLLOWERS" &&
  grep -Fq '.chipText(shown.isPeek, normal: .secondary, semibold: false)' "$FOLLOWERS" || {
    echo "FAIL: The transport must show distinct playhead and pointer updates with a stable chip" >&2
    exit 1
  }

echo "==> swift build ${ARCH_FLAG} --target SrtFlowCore（拿 SrtFlowCore 的模块和目标文件）"
# SwiftPM 的编译诊断走 stdout：静默成功可以，失败必须倾倒完整输出
#（>/dev/null 会把编译错误吞成无字天书，见 docs/bugfixes/ 2026-08-08 CI 首跑案例）。
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowCore 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build ${ARCH_FLAG} --show-bin-path)"

OUT="$(mktemp -d)/clockcheck"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

echo "==> 编译自检二进制"
xcrun swiftc \
  -target "$TRIPLE" \
  -wmo \
  -D DEBUG \
  -I "$BUILD_DIR/Modules" \
  -o "$OUT" \
  Sources/SrtFlow/VideoPreviewView.swift \
  Sources/SrtFlow/PlayerClockObservers.swift \
  Sources/SrtFlow/PreviewReadiness.swift \
  Sources/SrtFlow/ChainedScrub.swift \
  Sources/SrtFlow/HoverPreview.swift \
  Sources/SrtFlow/VideoDriftCheck.swift \
  Sources/SrtFlow/PlaybackTimeEstimate.swift \
  Sources/SrtFlow/PlaybackStartSync.swift \
  Sources/SrtFlow/PlaybackStartAudioTimeline.swift \
  Sources/SrtFlow/MainThreadWatchdog.swift \
  Sources/SrtFlow/MainThreadStackCapture.swift \
  Sources/SrtFlow/PacedPlayhead.swift \
  Sources/SrtFlow/PlaybackStop.swift \
  Sources/SrtFlow/TransportReadout.swift \
  Sources/SrtFlow/AudioEngine/PlaybackAudioSource.swift \
  Sources/SrtFlow/PerfCounters.swift \
  checks/PlayerClock/main.swift \
  checks/PlayerClock/PacedPlayheadChecks.swift \
  checks/PlayerClock/GoToStartChecks.swift \
  checks/PlayerClock/DetachChecks.swift \
  checks/PlayerClock/AudioSourceChecks.swift \
  checks/PlayerClock/SyncedStartChecks.swift \
  checks/PlayerClock/HoverChecks.swift \
  checks/PlayerClock/LandingChecks.swift \
  checks/PlayerClock/AudioTimelineChecks.swift \
  "$BUILD_DIR"/SrtFlowCore.build/*.o

# 卸片那一项要真的播放器和素材：现做一段 60 秒带声音的小视频（ffmpeg 同 check-text-render：vendor/ffmpeg 或
# SRTFLOW_FFMPEG）。要带声音：没有音轨时停着卸片不出那一拍晚到的回调，只测得到「在播」那一种。
FFMPEG="${SRTFLOW_FFMPEG:-$(pwd)/vendor/ffmpeg}"
CLIP="$(dirname "$OUT")/clip.mp4"
"$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i testsrc2=s=64x64:r=10:d=60 -f lavfi -i sine=f=440:d=60 \
  -shortest -c:v libx264 -pix_fmt yuv420p -c:a aac "$CLIP"

# 片尾的交错（自然播完再按播放、旧的「播到头」通知晚到）要一段很短的：2 秒、没有音轨。
SHORT="$(dirname "$OUT")/short.mp4"
"$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i testsrc2=s=64x64:r=10:d=2 -c:v libx264 -pix_fmt yuv420p -an "$SHORT"

# Play's start checks need a picture-only item like the preview's composition (no native audio pipeline to start),
# with a long GOP so that a native re-seek has to decode from a keyframe (SyncedStartChecks.swift).
PICTURE="$(dirname "$OUT")/picture.mp4"
"$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i testsrc2=s=64x64:r=30:d=20 -c:v libx264 -g 150 -pix_fmt yuv420p -an "$PICTURE"

echo "==> 运行"
"$OUT" "$CLIP" "$SHORT" "$PICTURE"
