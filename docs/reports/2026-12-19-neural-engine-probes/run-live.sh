#!/bin/bash
# Neural Engine plan N1, the live-episode half: builds both probes fresh (new names, so no compiled Neural Engine programs of
# theirs exist yet) and runs them while macOS's compile service is busy. Vision first; Kokoro starts once Vision's GPU / CPU
# runs are done, while Vision's default requests still wait. Reads the service's CPU with `ps` before, between and after;
# never signals it. Usage (from the repository root, under impl-briefs/tools/heavy-lock.sh):
#   docs/reports/2026-12-19-neural-engine-probes/run-live.sh <scratch folder> <Kokoro pack folder or -> [Vision probe] [other probe]
# Run 1: VisionLiveProbe + KokoroLiveProbe (the defaults); run 2: VisionRevisionProbe + KokoroLiveProbe; run 3: none +
# CrossLiveProbe (one waiting Vision request of a kind SkyCut doesn't use, everything else beside it).
# Writes vision.jsonl, kokoro.jsonl and service.txt into the scratch folder; nothing in the repository.
set -euo pipefail
OUT="${1:?usage: run-live.sh <scratch folder> <Kokoro pack folder or ->}"
PACK="${2:?usage: run-live.sh <scratch folder> <Kokoro pack folder or ->}"
VISION_PROBE="${3:-VisionLiveProbe}"
OTHER_PROBE="${4:-KokoroLiveProbe}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
mkdir -p "$OUT"
STAMP="$(date +%Y%m%d%H%M%S)"
SERVICE=ANECompilerService

service() {
  printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$1" >> "$OUT/service.txt"
  # pid, %CPU, elapsed, CPU time, command; matched by the executable's name only.
  ps -Ao pid=,pcpu=,etime=,time=,comm= | awk -v s="$SERVICE" '$5 ~ ("/" s "$") { print "  " $1, $2, $3, $4 }' >> "$OUT/service.txt"
}

if [ "$VISION_PROBE" != none ]; then
  nice swiftc -O "$HERE/$VISION_PROBE.swift" -o "$OUT/vision-live-$STAMP"
fi
if [ "$PACK" != "-" ]; then
  nice swiftc -O -parse-as-library -module-name "$OTHER_PROBE" \
    "$ROOT"/Sources/SrtFlowKokoro/*.swift "$HERE/$OTHER_PROBE.swift" -o "$OUT/kokoro-live-$STAMP"
fi

service "before"
VISION=""
if [ "$VISION_PROBE" != none ]; then
  nice "$OUT/vision-live-$STAMP" > "$OUT/vision.jsonl" 2> "$OUT/vision.stderr" &
  VISION=$!
  # Wait for Vision's GPU / CPU runs to end (its final wait follows), at most 30 minutes.
  for _ in $(seq 1 1800); do
    if grep -q '"event":"placed_done"' "$OUT/vision.jsonl" 2>/dev/null; then break; fi
    if ! kill -0 "$VISION" 2>/dev/null; then break; fi
    sleep 1
  done
  service "vision placed runs done"
fi
if [ "$PACK" != "-" ]; then
  nice "$OUT/kokoro-live-$STAMP" "$PACK" > "$OUT/kokoro.jsonl" 2> "$OUT/kokoro.stderr" || true
  service "kokoro done"
fi
if [ -n "$VISION" ]; then wait "$VISION" || true; fi
service "after"
